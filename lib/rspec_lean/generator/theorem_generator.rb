# frozen_string_literal: true

require_relative "function_generator"

module RSpecLean
  module Generator
    # Statements for the prover. Defining a proposition does not assert its truth.
    class TheoremGenerator
      def generate(theorem)
        raise SpecificationError, "expected IR theorem" unless theorem.instance_of?(IR::Theorem)

        source = FunctionGenerator.new.generate(theorem.target)
        goals = statements(theorem).each_with_index.map do |statement, i|
          name = "obligation#{i}"
          source << "\ndef #{name} : Prop :=\n  #{statement}\n"
          name
        end
        source << "\ndef specification : Prop := #{goals.join(' ∧ ')}\n"
      end

      def statements(theorem)
        expressions = ExpressionGenerator.new(theorem.parameters, theorem.target)
        prefix = context(theorem, expressions)
        theorem.obligations.map do |goal|
          guard = goal.guard ? "#{expressions.generate(goal.guard)} = true → " : ""
          "#{prefix}#{guard}#{expressions.generate(goal.claim)} = true"
        end
      end

      private

      def context(theorem, expressions)
        prefix = FunctionGenerator.binders(theorem.parameters)
        prefix = "∀ #{prefix}, " unless prefix.empty?
        prefix + theorem.bindings.map { |binding| expressions.bind(binding) }.join
      end
    end
  end
end
