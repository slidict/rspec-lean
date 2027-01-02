# frozen_string_literal: true

require_relative "list_support"

module RSpecLean
  module Prover
    # Builds a standalone Lean module that confirms one concrete candidate
    # counterexample: its guard (when present) must evaluate to true, and either
    # its claim must evaluate to false or a runtime safety condition must fail.
    module CounterexampleProof
      def counterexample_source(candidate)
        target = @theorem.target
        return unless supported?(target)

        return exception_counterexample_source(candidate, target) if candidate.exception?

        item = candidate.obligation
        prefix = "#{input_bindings(candidate.inputs)}#{bindings(candidate.binding_count)}"
        <<~LEAN
          #{Strategy::RECURSION}
          open scoped Classical
          #{ListSupport::QUIET}
          #{helper_definitions}
          #{subject_definition(target)}
          #{counterexample_guard_proof(item.guard, prefix) if item.guard}
          #{counterexample_claim_proof(candidate, prefix)}
        LEAN
      end

      private

      def exception_counterexample_source(candidate, target)
        target_safety = bounds(target.body, only: candidate.error)
        safety_def = if target_safety
                       "noncomputable def subjectSafety #{parameters(target)} : Prop := #{target_safety}"
                     end
        safety_goal = bounds(candidate.error_expression, only: candidate.error,
                             target_ref: target_safety && "subjectSafety")
        count = candidate.binding_count.nil? ? @theorem.bindings.size : candidate.binding_count
        prefix = "#{input_bindings(candidate.inputs)}#{bindings(count)}"
        <<~LEAN
          #{Strategy::RECURSION}
          open scoped Classical
          #{ListSupport::QUIET}
          #{helper_definitions}
          #{subject_definition(target)}
          #{safety_def}
          #{counterexample_guard_proof(candidate.error_guard, prefix) if candidate.error_guard}
          #{counterexample_error_proof(safety_goal, prefix, has_target_safety: !target_safety.nil?)}
        LEAN
      end

      def counterexample_error_proof(safety_goal, prefix, has_target_safety:)
        <<~LEAN
          theorem counterexample_error : #{prefix}¬ (#{safety_goal}) := by
            #{counterexample_tactics(extra_unfold: has_target_safety ? ['subjectSafety'] : [])}
          #print axioms counterexample_error
        LEAN
      end

      def input_bindings(inputs)
        @theorem.parameters.map do |param|
          "let #{name(param.name)} : #{Generator::Values::TYPES.fetch(param.type)} := " \
            "#{value_literal(inputs.fetch(param.name), param.type)}; "
        end.join
      end

      def value_literal(value, type)
        return "([#{value.map { |num| "(#{num} : Int)" }.join(', ')}] : List Int)" if type == IR::INTEGER_ARRAY

        return literal(value) unless IR::OPTIONAL.value?(type)

        constructor = value.nil? ? "none" : "some #{literal(value)}"
        "(#{constructor} : #{Generator::Values::TYPES.fetch(type)})"
      end

      def counterexample_guard_proof(guard, prefix)
        <<~LEAN
          theorem counterexample_guard : #{prefix}(#{emit(guard)} = true) := by
            #{counterexample_tactics}
          #print axioms counterexample_guard
        LEAN
      end

      # A false comparison alone does not establish the values shown in the failure.
      def refutation(candidate)
        claim = candidate.obligation.claim
        goal = "(#{emit(claim)} = false)"
        return goal unless claim.is_a?(IR::Binary) && IR::COMPARISONS.include?(claim.operator)

        "#{goal} ∧ #{operand_goal(claim.left, candidate.left)} ∧ #{operand_goal(claim.right, candidate.right)}"
      end

      def operand_goal(expr, value)
        "(#{emit(expr)} = #{value_literal(value, expr.type)})"
      end

      def counterexample_claim_proof(candidate, prefix)
        <<~LEAN
          theorem counterexample_claim : #{prefix}#{refutation(candidate)} := by
            #{counterexample_tactics}
          #print axioms counterexample_claim
        LEAN
      end

      def counterexample_tactics(extra_unfold: [])
        unfold = (extra_unfold + helper_unfold_names).join(", ")
        alternatives = [
          "decide",
          "(simp [#{unfold}]; done)",
          "(simp [#{unfold}] <;> (first | decide | omega | grind); done)",
          "((try simp [#{unfold}]) <;> (repeat' split) <;> (try simp_all) <;> (first | omega | decide | grind); done)"
        ]
        "first\n  | #{alternatives.join("\n  | ")}"
      end
    end
  end
end
