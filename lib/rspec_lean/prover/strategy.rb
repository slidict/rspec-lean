# frozen_string_literal: true

require_relative "../ir/theorem"

module RSpecLean
  module Prover
    # Encode names because IR symbols may contain arbitrary Ruby punctuation.
    class Strategy
      TYPES = { integer: "Int", boolean: "Prop" }.freeze
      OPS = IR::ARITHMETIC.to_h { |op| [op, op.to_s] }.merge(
        :== => "=", :!= => "≠", :< => "<", :<= => "≤", :> => ">", :>= => "≥", :"&&" => "∧", :"||" => "∨"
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
            first
            | (repeat refine ⟨0, ?_⟩); decide
            | (repeat refine ⟨1, ?_⟩); decide
            | (repeat refine ⟨-1, ?_⟩); decide
          #print axioms reachable#{index}
        LEAN
      end

      def emit(expr)
        case expr
        when IR::Literal then "(#{expr.value} : Int)"
        when IR::Variable then name(expr.name)
        when IR::Binary then "(#{emit(expr.left)} #{OPS.fetch(expr.operator)} #{emit(expr.right)})"
        when IR::Unary then unary(expr)
        else composite(expr)
        end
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

        "(#{expr.operator == :! ? '¬' : '-'} #{arg})"
      end

      def branch(expr)
        "(if #{emit(expr.condition)} then #{emit(expr.consequent)} else #{emit(expr.alternative)})"
      end
    end
  end
end
