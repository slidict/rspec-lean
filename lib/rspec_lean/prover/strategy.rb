# frozen_string_literal: true

require_relative "../ir/theorem"
require_relative "list_support"
require_relative "fetch_bounds"
require_relative "proof_spans"

module RSpecLean
  module Prover
    # Try all small tuples. For longer signatures, vary each ternary digit of
    # the parameter positions so that later parameters also get mixed values.
    module GuardWitnesses
      VALUES = [0, 1, -1].freeze
      # An Array parameter takes the array that stands for each of the three values:
      # empty, one element, and three elements with a zero and a repeated sign.
      ARRAYS = { 0 => "([] : List Int)", 1 => "([1] : List Int)", -1 => "([-1, 0, 1] : List Int)" }.freeze

      # The Lean literal that stands for `value` as a parameter of `type`.
      def self.literal(type, value)
        type == IR::INTEGER_ARRAY ? ARRAYS.fetch(value) : value.to_s
      end

      def self.assignments(count)
        return VALUES.repeated_permutation(count) if count <= VALUES.size

        uniform = VALUES.map { |value| [value] * count }
        (uniform + mixed_assignments(count)).uniq
      end

      def self.mixed_assignments(count)
        [1, 3, 9, 27].flat_map do |stride|
          VALUES.permutation.map do |order|
            Array.new(count) { |index| order[(index / stride) % VALUES.size] }
          end
        end
      end
      private_class_method :mixed_assignments
    end

    # Encode names because IR symbols may contain arbitrary Ruby punctuation.
    class Strategy
      include ListSupport
      include FetchBounds
      extend ProofSpans

      TYPES = { integer: "Int", boolean: "Prop", integer_array: "List Int" }.freeze
      OPS = IR::ARITHMETIC.to_h { |op| [op, op.to_s] }.merge(
        :== => "=", :!= => "≠", :< => "<", :<= => "≤", :> => ">", :>= => "≥", :"&&" => "∧", :"||" => "∨"
      ).freeze

      def initialize(theorem)
        @theorem = theorem
      end

      def source
        target = @theorem.target
        return unless supported?(target)

        definition = "noncomputable def subject #{parameters(target)} : #{TYPES.fetch(target.body.type)} := " \
                     "#{emit(target.body)}"
        proofs = @theorem.obligations.each_with_index.map { |item, i| proof(item, i) }.join("\n")
        <<~LEAN
          open scoped Classical
          #{QUIET if lists?}
          #{FETCH if fetch?}
          #{definition}
          #{fetch_checks if fetch?}
          #{proofs}
        LEAN
      end

      private

      def supported?(target)
        params = target.parameters + @theorem.parameters
        TYPES.key?(target.body.type) && params.all? { |param| TYPES.key?(param.type) }
      end

      def name(key)
        "v#{key.encoding.name.unpack1('H*')}_#{key.to_s.unpack1('H*')}"
      end

      def parameters(node)
        node.parameters.map { |p| "(#{name(p.name)} : #{TYPES.fetch(p.type)})" }.join(" ")
      end

      def bindings
        @theorem.bindings.map { |b| "let #{name(b.name)} := #{emit(b.value)}; " }.join
      end

      def proof(item, index)
        goal = emit(item.claim)
        goal = "(#{emit(item.guard)} → #{goal})" if item.guard
        statement = "#{bindings}#{goal}"
        witness = existence(item.guard, index) if item.guard
        <<~LEAN
          #{witness}
          theorem claim#{index} #{parameters(@theorem)} : #{statement} := by
            #{tactics(statement)}
          #print axioms claim#{index}
        LEAN
      end

      def tactics(statement)
        return list_tactics if lists?

        steps = []
        steps << "(try simp only [subject])" if statement.include?("subject")
        steps << "(repeat' split)" if statement.include?("if ") || emit(@theorem.target.body).include?("if ")
        steps << "(first | omega | decide)"
        steps.join(" <;> ")
      end

      # A concrete witness suffices. Failure to find one leaves the goal open.
      def existence(guard, index)
        params = parameters(@theorem)
        prefix = "∃ #{params}, " unless params.empty?
        <<~LEAN
          theorem reachable#{index} : #{prefix}#{bindings}#{emit(guard)} := by
            #{params.empty? ? 'decide' : witness_tactics(@theorem.parameters.size)}
          #print axioms reachable#{index}
        LEAN
      end

      def witness_tactics(count)
        types = @theorem.parameters.map(&:type)
        candidates = GuardWitnesses.assignments(count).map do |tuple|
          literals = tuple.zip(types).map { |value, type| GuardWitnesses.literal(type, value) }
          "| refine ⟨#{literals.join(', ')}, ?_⟩; decide"
        end
        (["first"] + candidates).join("\n  ")
      end

      def emit(expr)
        case expr
        when IR::Literal then "(#{expr.value} : Int)"
        when IR::Variable then name(expr.name)
        when IR::Binary then binary(expr)
        when IR::Unary then unary(expr)
        else composite(expr)
        end
      end

      def binary(expr)
        operator = expr.operator == :+ && expr.type == IR::INTEGER_ARRAY ? "++" : OPS.fetch(expr.operator)
        "(#{emit(expr.left)} #{operator} #{emit(expr.right)})"
      end

      def composite(expr)
        case expr
        when IR::ArrayLiteral, IR::Send, IR::Iteration then emit_list(expr)
        when IR::Call then "(subject #{expr.arguments.map { |arg| emit(arg) }.join(' ')})"
        when IR::Let then "(let #{name(expr.name)} := #{emit(expr.value)}; #{emit(expr.body)})"
        when IR::Conditional then branch(expr)
        else raise ArgumentError, "unsupported expression"
        end
      end

      def unary(expr)
        arg = emit(expr.argument)
        return "((Int.natAbs #{arg}) : Int)" if expr.operator == :abs
        return list_unary(expr.operator, arg) if IR::ARRAY_UNARY.include?(expr.operator)

        "(#{expr.operator == :! ? '¬' : '-'} #{arg})"
      end

      def branch(expr)
        "(if #{emit(expr.condition)} then #{emit(expr.consequent)} else #{emit(expr.alternative)})"
      end
    end
  end
end
