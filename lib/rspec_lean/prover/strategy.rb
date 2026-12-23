# frozen_string_literal: true

require_relative "../generator/expression_generator"

module RSpecLean
  module Prover
    # Try all small tuples. For longer signatures, vary each ternary digit of
    # the parameter positions so that later parameters also get mixed values.
    module GuardWitnesses
      VALUES = [0, 1, -1].freeze

      def self.assignments(count)
        return VALUES.repeated_permutation(count) if count <= VALUES.size

        uniform = VALUES.map { |value| [value] * count }
        (uniform + mixed_assignments(count)).uniq
      end

      def self.strings(guard)
        ([""] + string_literals(guard) + %w[a b]).uniq.take(3).map { |text| Generator::Values.codepoints(text) }
      end

      def self.string_literals(expr)
        return [expr.value] if expr.is_a?(IR::Literal) && expr.type == IR::STRING
        return expr.flat_map { |item| string_literals(item) } if expr.is_a?(Array)
        return [] unless expr.is_a?(IR::Expression)

        expr.to_h.values.flat_map { |child| string_literals(child) }
      end
      private_class_method :string_literals

      def self.values(tuple, parameters, strings)
        tuple.zip(parameters).map do |number, param|
          case param.type
          when IR::BOOLEAN then number.zero? ? "false" : "true"
          when IR::STRING then strings[number]
          else number
          end
        end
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

    # Translate typed terms into the standalone proof module.
    module Terms
      private

      def emit(expr)
        case expr
        when IR::Literal then literal(expr.value)
        when IR::Lift then lift(expr) { emit(expr.argument) }
        when IR::Variable then name(expr.name)
        when IR::Binary then binary(expr)
        when IR::Unary then unary(expr)
        else composite(expr)
        end
      end

      def binary(expr)
        op = expr.type == IR::STRING ? "++" : Strategy::OPS.fetch(expr.operator)
        term = "(#{emit(expr.left)} #{op} #{emit(expr.right)})"
        IR::COMPARISONS.include?(expr.operator) ? "(decide #{term})" : term
      end

      def composite(expr)
        case expr
        when IR::Call then "(subject #{expr.arguments.map { |arg| emit(arg) }.join(' ')})"
        when IR::Let then "(let #{name(expr.name)} := #{emit(expr.value)}; #{emit(expr.body)})"
        when IR::Conditional then branch(expr)
        else raise ArgumentError, "unsupported expression"
        end
      end

      def unary(expr)
        arg = emit(expr.argument)
        return "((Int.natAbs #{arg}) : Int)" if expr.operator == :abs

        "(#{expr.operator == :! ? '!' : '-'} #{arg})"
      end

      def branch(expr)
        "(if #{emit(expr.condition)} then #{emit(expr.consequent)} else #{emit(expr.alternative)})"
      end
    end

    # Encode names because IR symbols may contain arbitrary Ruby punctuation.
    class Strategy
      include Generator::Values
      include Terms

      OPS = IR::ARITHMETIC.to_h { |op| [op, op.to_s] }.merge(
        :== => "=", :!= => "≠", :< => "<", :<= => "≤", :> => ">", :>= => "≥", :"&&" => "&&", :"||" => "||"
      ).freeze

      def initialize(theorem)
        @theorem = theorem
      end

      def source
        target = @theorem.target
        return unless supported?(target)

        <<~LEAN
          open scoped Classical
          noncomputable def subject #{parameters(target)} : #{TYPES.fetch(target.body.type)} := #{emit(target.body)}
          #{@theorem.obligations.each_with_index.map { |item, i| proof(item, i) }.join("\n")}
        LEAN
      end

      # Where each generated proof sits in the source: its `by` as [line, column]
      # in Lean's numbering (1-based lines, 0-based columns) and the last line
      # before its axiom report. Only errors inside these spans are failed proofs.
      def self.proof_spans(source)
        lines = source.lines
        lines.each_with_index.filter_map do |line, index|
          column = line.index(/:= by\s*$/) or next
          report = ((index + 1)...lines.size).find { |i| lines[i].start_with?("#print axioms ") } || lines.size
          [[index + 1, column + 3], report]
        end
      end

      # Whether every [line, column] position lies inside a generated proof.
      def self.within_proofs?(source, positions)
        spans = proof_spans(source)
        positions.all? do |line, column|
          spans.any? { |(first, start), last| ([line, column] <=> [first, start]) >= 0 && line <= last }
        end
      end

      private

      def supported?(target)
        params = target.parameters + @theorem.parameters
        TYPES.key?(target.body.type) && params.all? { |param| IR::INPUTS.value?(param.type) }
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
        steps = []
        steps << "(try simp only [subject])" if statement.include?("subject")
        steps << "(repeat' split)" if statement.include?("if ") || emit(@theorem.target.body).include?("if ")
        steps << "(try simp_all)"
        steps << "(first | omega | decide | grind)"
        steps.join(" <;> ")
      end

      # A concrete witness suffices. Failure to find one leaves the goal open.
      def existence(guard, index)
        params = parameters(@theorem)
        prefix = "∃ #{params}, " unless params.empty?
        <<~LEAN
          theorem reachable#{index} : #{prefix}#{bindings}#{emit(guard)} := by
            #{params.empty? ? 'decide' : witness_tactics(guard)}
          #print axioms reachable#{index}
        LEAN
      end

      def witness_tactics(guard)
        strings = GuardWitnesses.strings(guard)
        candidates = GuardWitnesses.assignments(@theorem.parameters.size).map do |tuple|
          values = GuardWitnesses.values(tuple, @theorem.parameters, strings)
          "| refine ⟨#{values.join(', ')}, ?_⟩; decide"
        end.uniq
        (["first"] + candidates).join("\n  ")
      end
    end
  end
end
