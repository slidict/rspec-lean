# frozen_string_literal: true

require "rbconfig/sizeof"

module RSpecLean
  module Prover
    # Ruby converts an Array#fetch index to a signed C long before checking
    # the array length. A default does not prevent RangeError on overflow.
    module FetchBounds
      MIN_INDEX = RbConfig::LIMITS.fetch("LONG_MIN")
      MAX_INDEX = RbConfig::LIMITS.fetch("LONG_MAX")

      private

      # Check the target at its actual arguments, which may be bounded by a
      # guard even when the target would raise for other Integer arguments.
      def fetch_checks
        @target_bounds = bounds(@theorem.target.body)
        proofs = bounds_goals.each_with_index.map { |goal, i| bounds_proof(goal, i) }
        [bounds_definition, *proofs].compact.join("\n")
      end

      def bounds_goals
        checks = @theorem.bindings.map { |binding| bounds(binding.value) }
        # A guard joins conditions with &&, so each one is checked only where Ruby evaluates it.
        @theorem.conditions.each { |condition| checks << bounds(condition) }
        @theorem.obligations.each do |item|
          checks << bounds(item.guard) if item.guard
          checks << guarded_bounds(item.guard, bounds(item.claim))
        end
        checks.compact
      end

      def bounds_definition
        return unless @target_bounds

        "noncomputable def subjectBounds #{parameters(@theorem.target)} : Prop := #{@target_bounds}"
      end

      def bounds_proof(goal, index)
        unfold = @target_bounds ? "subjectBounds, subject, rubyFetch" : "subject, rubyFetch"
        <<~LEAN
          theorem bounds#{index} #{parameters(@theorem)} : #{bindings}#{goal} := by
            first | omega | (simp [#{unfold}] <;> omega)
          #print axioms bounds#{index}
        LEAN
      end

      def guarded_bounds(condition, goal, negate: false)
        return goal unless condition && goal

        "(#{'¬ ' if negate}#{emit(condition)} → #{goal})"
      end

      # nil means the expression needs no additional proof.
      def bounds(expr)
        parts = case expr
                when IR::Let then let_bounds(expr)
                when IR::Iteration then iteration_bounds(expr)
                when IR::Conditional then branch_bounds(expr)
                when IR::Binary then binary_bounds(expr)
                else eager_bounds(expr)
                end
        goals = parts.compact
        goals.size > 1 ? "(#{goals.join(' ∧ ')})" : goals.first
      end

      def eager_bounds(expr)
        checks = []
        expr.each_child { |child| checks << bounds(child) }
        if expr.is_a?(IR::Send) && expr.name == :fetch
          index = emit(expr.arguments.first)
          checks << "(let i := #{index}; #{MIN_INDEX} ≤ i ∧ i ≤ #{MAX_INDEX})"
        elsif expr.is_a?(IR::Call) && @target_bounds
          checks << "(subjectBounds #{expr.arguments.map { |arg| emit(arg) }.join(' ')})"
        end
        checks
      end

      def let_bounds(expr)
        body = bounds(expr.body)
        [bounds(expr.value), body && "(let #{name(expr.name)} := #{emit(expr.value)}; #{body})"]
      end

      # Conservatively require safety for every element even for any? and all?.
      def iteration_bounds(expr)
        body = bounds(expr.body)
        check = format(ListSupport::ITERATIONS.fetch(:all?), v: name(expr.parameter),
                       body:, list: emit(expr.receiver)) if body
        [bounds(expr.receiver), check]
      end

      def branch_bounds(expr)
        [bounds(expr.condition), guarded_bounds(expr.condition, bounds(expr.consequent)),
         guarded_bounds(expr.condition, bounds(expr.alternative), negate: true)]
      end

      def binary_bounds(expr)
        right = bounds(expr.right)
        if IR::LOGICAL.include?(expr.operator)
          right = guarded_bounds(expr.left, right, negate: expr.operator == :"||")
        end
        [bounds(expr.left), right]
      end
    end
  end
end
