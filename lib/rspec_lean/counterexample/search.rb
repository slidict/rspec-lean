# frozen_string_literal: true

require_relative "../ir/evaluator"
require_relative "candidates"

module RSpecLean
  module Counterexample
    # A concrete input assignment for which IR evaluation found either an
    # obligation's guard true (or absent) and its claim false, or a runtime
    # error (ZeroDivisionError or invalid clamp bounds ArgumentError). Must
    # still be confirmed by Lean before being reported as a counterexample.
    Candidate = Data.define(:inputs, :obligation_index, :obligation, :left, :right, :operator,
                            :error, :error_expression, :error_guard, :error_location, :binding_count) do
      def initialize(error: nil, error_expression: nil, error_guard: nil, error_location: nil,
                     binding_count: nil, **fields)
        super
      end

      def exception? = !error.nil?

      def guard
        exception? ? error_guard : obligation&.guard
      end

      def location
        loc = error_location || obligation&.location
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
          env, failure = evaluate_checked_bindings(inputs)
          return [:failed, failure] if failure

          # Conditions can raise even on a path with no assertions.
          failure = evaluate_checked_conditions(inputs, env)
          return [:failed, failure] if failure

          evaluate_obligations(inputs, env)
        rescue RangeError
          [:skipped, nil]
        end

        private

        def evaluate_checked_bindings(inputs)
          env = inputs.dup
          @theorem.bindings.each_with_index do |binding, idx|
            if binding.guard
              holds = catch_runtime_error(inputs, binding.guard, nil, binding.location, idx) do
                evaluate(binding.guard, env, @theorem.target)
              end
              return [nil, holds] if holds.is_a?(Candidate)
              next unless holds
            end

            value = catch_runtime_error(inputs, binding.value, binding.guard, binding.location, idx) do
              evaluate(binding.value, env, @theorem.target)
            end
            return [nil, value] if value.is_a?(Candidate)

            env[binding.name] = value
          end
          [env, nil]
        end

        def evaluate_checked_conditions(inputs, env)
          count = @theorem.bindings.size
          @theorem.conditions.each do |condition|
            loc = condition.location || @theorem.location
            result = catch_runtime_error(inputs, condition, nil, loc, count) do
              evaluate(condition, env, @theorem.target)
            end
            return result if result.is_a?(Candidate)
          end
          nil
        end

        def evaluate_obligations(inputs, env)
          matched = false
          count = @theorem.bindings.size
          @theorem.obligations.each_with_index do |obligation, index|
            if obligation.guard
              holds = catch_runtime_error(inputs, obligation.guard, nil, obligation.location, count,
                                          obligation_index: index, obligation:) do
                evaluate(obligation.guard, env, @theorem.target)
              end
              return [:failed, holds] if holds.is_a?(Candidate)
              next unless holds
            end

            matched = true
            outcome = catch_runtime_error(inputs, obligation.claim, obligation.guard, obligation.location, count,
                                          obligation_index: index, obligation:) do
              evaluate_claim(obligation.claim, env, @theorem.target)
            end
            return [:failed, outcome] if outcome.is_a?(Candidate)

            holds, left, right, operator = outcome
            next if holds

            check_reported_size(left, right)
            candidate = Candidate.new(inputs:, obligation_index: index, obligation:, left:, right:, operator:)
            return [:failed, candidate]
          end
          [matched ? :checked : :skipped, nil]
        end

        def catch_runtime_error(inputs, expr, guard, loc, binding_count, obligation_index: nil, obligation: nil)
          yield
        rescue ZeroDivisionError, IR::ClampBoundsError => e
          error = e.is_a?(ZeroDivisionError) ? :zero_division : :clamp_bounds
          Candidate.new(inputs:, obligation_index:, obligation:, left: nil, right: nil, operator: nil,
                        error:, error_expression: expr, error_guard: guard, error_location: loc, binding_count:)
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
