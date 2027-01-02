# frozen_string_literal: true

require_relative "../ir/evaluator"
require_relative "candidates"

module RSpecLean
  module Counterexample
    # A concrete input assignment for which IR evaluation found an obligation's
    # guard true (or absent) and its claim false. Must still be confirmed by
    # Lean before being reported as a counterexample.
    Candidate = Data.define(:inputs, :obligation_index, :obligation, :left, :right, :operator) do
      def location
        loc = obligation.location
        loc ? [loc.file, loc.line].freeze : nil
      end
    end

    # Result of running a bounded pre-proof search: either a candidate
    # counterexample or nil, together with how many precondition-satisfying
    # combinations were checked.
    Outcome = Data.define(:candidate, :checked)

    # Searches small candidate inputs using the pure IR evaluator before
    # invoking Lean for a full proof. Combinations that do not satisfy any
    # obligation's guard are never counted as checked.
    class Search
      DEFAULT_MAX_CHECKS = 500
      DEFAULT_MAX_ATTEMPTS = 2000
      DEFAULT_TIME_LIMIT = 0.5

      def initialize(max_checks: DEFAULT_MAX_CHECKS, max_attempts: DEFAULT_MAX_ATTEMPTS,
                     time_limit: DEFAULT_TIME_LIMIT)
        @max_checks = max_checks
        @max_attempts = max_attempts
        @time_limit = time_limit
      end

      def call(theorem)
        deadline = monotonic_now + @time_limit
        checked = attempts = 0
        Candidates.new(theorem).each_assignment do |inputs|
          break if limit_reached?(checked, attempts, deadline)

          attempts += 1
          status, candidate = check_assignment(theorem, inputs)
          return Outcome.new(candidate:, checked: checked + 1) if candidate

          checked += 1 if status == :checked
        end
        Outcome.new(candidate: nil, checked:)
      end

      private

      def limit_reached?(checked, attempts, deadline)
        checked >= @max_checks || attempts >= @max_attempts || monotonic_now >= deadline
      end

      def check_assignment(theorem, inputs)
        env = IR::Evaluator.evaluate_bindings(theorem, inputs)
        evaluate_obligations(theorem, inputs, env)
      rescue RangeError
        [:skipped, nil]
      end

      def evaluate_obligations(theorem, inputs, env)
        matched = false
        theorem.obligations.each_with_index do |obligation, index|
          status, candidate = check_obligation(theorem, obligation, index, inputs, env)
          return [:failed, candidate] if candidate

          matched = true if status == :checked
        end
        [matched ? :checked : :skipped, nil]
      end

      def check_obligation(theorem, obligation, index, inputs, env)
        return [:skipped, nil] unless guard_satisfied?(obligation.guard, env, theorem.target)

        holds, left, right, operator = IR::Evaluator.evaluate_claim(obligation.claim, env, theorem.target)
        return [:checked, nil] if holds

        candidate = Candidate.new(inputs:, obligation_index: index, obligation:, left:, right:, operator:)
        [:failed, candidate]
      rescue RangeError
        [:skipped, nil]
      end

      def guard_satisfied?(guard, env, target)
        return true unless guard

        IR::Evaluator.evaluate(guard, env, target) == true
      end

      def monotonic_now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
