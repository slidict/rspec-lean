# frozen_string_literal: true

require "rbconfig/sizeof"

module RSpecLean
  module Prover
    # Safety obligations for partial Ruby operations:
    # - Array#fetch(index, default): index must fit a signed C long (RangeError otherwise)
    # - Integer#/, Integer#%, div, modulo: divisor must be nonzero (ZeroDivisionError otherwise)
    # - Integer#clamp(min, max): min <= max (ArgumentError otherwise)
    module FetchBounds
      MIN_INDEX = RbConfig::LIMITS.fetch("LONG_MIN")
      MAX_INDEX = RbConfig::LIMITS.fetch("LONG_MAX")

      private

      def safety_checks?
        fetch? || division_op? || clamp?
      end

      # Check the target at its actual arguments, which may be bounded by a
      # guard even when the target would raise for other Integer arguments.
      def fetch_checks
        @target_bounds = bounds(@theorem.target.body)
        proofs = bounds_goals.each_with_index.map { |(goal, roots), i| bounds_proof(goal, roots, i) }
        [bounds_definition, *proofs].compact.join("\n")
      end

      def bounds_goals
        checks = []
        @theorem.bindings.each do |binding|
          checks << [bounds(binding.guard), [binding.guard]] if binding.guard
          goal = guarded_bounds(binding.guard, bounds(binding.value))
          checks << [goal, [binding.guard, binding.value]] if goal
        end
        # A guard joins conditions with &&, so each one is checked only where Ruby evaluates it.
        @theorem.conditions.each do |condition|
          goal = bounds(condition)
          checks << [goal, [condition]] if goal
        end
        @theorem.obligations.each do |item|
          if item.guard
            guard_goal = bounds(item.guard)
            checks << [guard_goal, [item.guard]] if guard_goal
          end
          claim_goal = guarded_bounds(item.guard, bounds(item.claim))
          checks << [claim_goal, [item.guard, item.claim]] if claim_goal
        end
        checks.select { |goal, _| goal }
      end

      def bounds_definition
        return unless @target_bounds

        "noncomputable def subjectBounds #{parameters(@theorem.target)} : Prop := #{@target_bounds}"
      end

      def bounds_proof(goal, roots, index)
        unfold_list = []
        unfold_list << "subjectBounds" if @target_bounds
        unfold_list.concat(helper_unfold_names)
        unfold = unfold_list.join(", ")
        facts = div_facts_for(*roots)
        prefix = facts.empty? ? "" : "#{facts.join('; ')}; "
        fallback = "((try dsimp only at *) <;> (try simp only [#{unfold}] at *) <;> " \
                   "(try simp_all) <;> (repeat' split) <;> (try simp_all) <;> (try intros) <;> " \
                   "(first | omega | decide | grind | decide))"
        <<~LEAN
          theorem bounds#{index} #{parameters(@theorem)} : #{bindings}#{goal} := by
            #{prefix}first | omega | (simp [#{unfold}] <;> omega) | #{fallback}
          #print axioms bounds#{index}
        LEAN
      end

      def guarded_bounds(condition, goal, negate: false)
        return goal unless condition && goal

        "(#{'¬ ' if negate}#{emit(condition)} → #{goal})"
      end

      # nil means the expression needs no additional proof.
      # `only:` filters to a single safety class (:fetch, :zero_division, :clamp_bounds)
      # when confirming a concrete exception counterexample.
      def bounds(expr, only: nil, target_ref: nil)
        parts = case expr
                when IR::Let then let_bounds(expr, only:, target_ref:)
                when IR::Iteration then iteration_bounds(expr, only:, target_ref:)
                when IR::Conditional then branch_bounds(expr, only:, target_ref:)
                when IR::Binary then binary_bounds(expr, only:, target_ref:)
                else eager_bounds(expr, only:, target_ref:)
                end
        goals = parts.compact
        goals.size > 1 ? "(#{goals.join(' ∧ ')})" : goals.first
      end

      def eager_bounds(expr, only: nil, target_ref: nil)
        checks = []
        expr.each_child { |child| checks << bounds(child, only:, target_ref:) }
        checks << direct_safety_check(expr, only:, target_ref:)
        checks
      end

      def direct_safety_check(expr, only:, target_ref:)
        if expr.is_a?(IR::Send) && expr.name == :fetch && (only.nil? || only == :fetch)
          "(let i := #{emit(expr.arguments.first)}; #{MIN_INDEX} ≤ i ∧ i ≤ #{MAX_INDEX})"
        elsif expr.is_a?(IR::Send) && expr.name == :clamp && (only.nil? || only == :clamp_bounds)
          "(#{emit(expr.arguments.first)} ≤ #{emit(expr.arguments.last)})"
        elsif expr.is_a?(IR::Call)
          ref = only ? target_ref : (@target_bounds && "subjectBounds")
          "(#{ref} #{expr.arguments.map { |arg| emit(arg) }.join(' ')})" if ref
        end
      end

      def let_bounds(expr, only: nil, target_ref: nil)
        body = bounds(expr.body, only:, target_ref:)
        [bounds(expr.value, only:, target_ref:), body && "(let #{name(expr.name)} := #{emit(expr.value)}; #{body})"]
      end

      # Conservatively require safety for every element even for any? and all?.
      def iteration_bounds(expr, only: nil, target_ref: nil)
        body = bounds(expr.body, only:, target_ref:)
        check = format(ListSupport::EVERY, v: name(expr.parameter),
                       body:, list: emit(expr.receiver)) if body
        [bounds(expr.receiver, only:, target_ref:), check]
      end

      def branch_bounds(expr, only: nil, target_ref: nil)
        [bounds(expr.condition, only:, target_ref:),
         guarded_bounds(expr.condition, bounds(expr.consequent, only:, target_ref:)),
         guarded_bounds(expr.condition, bounds(expr.alternative, only:, target_ref:), negate: true)]
      end

      def binary_bounds(expr, only: nil, target_ref: nil)
        right = bounds(expr.right, only:, target_ref:)
        if IR::LOGICAL.include?(expr.operator)
          right = guarded_bounds(expr.left, right, negate: expr.operator == :"||")
        end
        div_check = if %i[/ %].include?(expr.operator) && (only.nil? || only == :zero_division)
                      "(#{emit(expr.right)} ≠ 0)"
                    end
        [bounds(expr.left, only:, target_ref:), right, div_check]
      end
    end
  end
end
