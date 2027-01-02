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
        return Outcome.new(candidate: nil, checked: 0) unless @max_checks.positive? && @max_attempts.positive?

        checked = 0
        each_trial(theorem) do |status, candidate|
          return Outcome.new(candidate:, checked: checked + 1) if candidate

          checked += 1 if status == :checked
          break if checked >= @max_checks
        end
        Outcome.new(candidate: nil, checked:)
      end

      private

      def each_trial(theorem)
        deadline = monotonic_now + @time_limit
        check_time = proc { return if monotonic_now >= deadline }
        evaluation = Evaluation.new(theorem, &check_time)
        inputs_list = Candidates.new(theorem, &check_time).each_assignment
        inputs_list.lazy.take(@max_attempts).each do |inputs|
          result = evaluation.check_assignment(inputs)
          check_time.call
          yield(*result)
        end
      end

      def monotonic_now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      # Check the budget inside nested iterations as well as between inputs.
      # Repeated squaring or doubling can exhaust memory before the next tick.
      class Evaluation
        include IR::Evaluator

        MAX_SIZE = 65_536

        def initialize(theorem, &check_time)
          @theorem = theorem
          @check_time = check_time
        end

        def evaluate(...)
          @check_time.call
          value = super
          size = case value
                 when Integer then value.bit_length
                 when Array then value.length
                 when String then value.bytesize
                 end
          raise RangeError if size && size > MAX_SIZE

          value
        end

        def check_assignment(inputs)
          env = evaluate_bindings(@theorem, inputs)
          # Conditions can raise even on a path with no assertions.
          @theorem.conditions.each { |condition| evaluate(condition, env, @theorem.target) }
          evaluate_obligations(inputs, env)
        rescue RangeError
          [:skipped, nil]
        end

        private

        def evaluate_obligations(inputs, env)
          matched = false
          @theorem.obligations.each_with_index do |obligation, index|
            next if obligation.guard && !evaluate(obligation.guard, env, @theorem.target)

            matched = true
            holds, left, right, operator = evaluate_claim(obligation.claim, env, @theorem.target)
            next if holds

            check_reported_size(left, right)
            candidate = Candidate.new(inputs:, obligation_index: index, obligation:, left:, right:, operator:)
            return [:failed, candidate]
          end
          [matched ? :checked : :skipped, nil]
        end

        # The Lean source and the failure message write out every element, even
        # when a small array repeats one large integer many times.
        def check_reported_size(*values)
          raise RangeError if values.grep(Array).any? { |value| value.sum(&:bit_length) > MAX_SIZE }
        end
      end
    end
  end
end
