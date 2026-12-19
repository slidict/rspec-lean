# frozen_string_literal: true

require_relative "function_generator"

module RSpecLean
  module Generator
    # Statements over RSpecLean.Ruby. Defining a proposition does not assert its
    # truth. The verifier uses them only to check that a declaration can be
    # expressed; the prover builds its own source from the IR.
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
        parameters = theorem.parameters
        expressions = ExpressionGenerator.new(parameters, theorem.target)
        bindings = generate_bindings(theorem, expressions)
        prefix = universal_prefix(parameters) + bindings
        theorem.obligations.flat_map do |goal|
          claim = "#{expressions.generate(goal.claim)} = true"
          next ["#{prefix}#{claim}"] unless goal.guard

          guard = expressions.generate(goal.guard)
          ["#{prefix}#{guard} = true → #{claim}", reachability(parameters, bindings, guard)]
        end
      end

      private

      def generate_bindings(theorem, expressions)
        theorem.bindings.map { |binding| expressions.bind(binding) }.join
      end

      def universal_prefix(parameters)
        return "" if parameters.empty?

        "∀ #{FunctionGenerator.binders(parameters)}, "
      end

      # reachable quantifies one input. Existentially bind any preceding inputs.
      def reachability(parameters, bindings, guard)
        inputs = FunctionGenerator.binder_list(parameters)
        input = inputs.pop || "(_ : Unit)"
        prefix = inputs.empty? ? "" : "∃ #{inputs.join(' ')}, "
        "#{prefix}RSpecLean.Ruby.reachable (fun #{input} => #{bindings}#{guard})"
      end
    end
  end
end
