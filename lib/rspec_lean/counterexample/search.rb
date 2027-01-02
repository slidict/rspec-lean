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
          @steps = indexed_steps(theorem.steps)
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
          env = inputs.dup
          matched = false
          @steps.each do |step, count, index|
            result = check_step(step, inputs, env, count, index)
            return [:failed, result] if result.is_a?(Candidate)

            matched = true if step.is_a?(IR::Obligation) && result
          end
          [matched ? :checked : :skipped, nil]
        rescue RangeError
          [:skipped, nil]
        end

        private

        def indexed_steps(steps)
          count = index = 0
          steps.map do |step|
            entry = [step, count, index]
            count += 1 if step.is_a?(IR::Binding)
            index += 1 if step.is_a?(IR::Obligation)
            entry
          end
        end

        def check_step(step, inputs, env, count, index)
          return check_condition(step, inputs, env, count) if step.is_a?(IR::Expression)

          if step.guard
            holds = check_condition(step.guard, inputs, env, count)
            return holds unless holds.equal?(true)
          end
          return check_obligation(step, inputs, env, count, index) if step.is_a?(IR::Obligation)

          check_binding(step, inputs, env, count)
        end

        def check_binding(binding, inputs, env, count)
          catch_runtime_error(inputs, binding.value, binding.guard, binding.location, count) do
            env[binding.name] = evaluate(binding.value, env, @theorem.target)
          end
        end

        def check_condition(expr, inputs, env, count)
          catch_runtime_error(inputs, expr, nil, expr.location || @theorem.location, count) do
            evaluate(expr, env, @theorem.target)
          end
        end

        def check_obligation(obligation, inputs, env, count, index)
          catch_runtime_error(inputs, obligation.claim, obligation.guard, obligation.location, count,
                              obligation_index: index, obligation:) do
            holds, left, right, operator = evaluate_claim(obligation.claim, env, @theorem.target)
            next true if holds

            check_reported_size(left, right)
            Candidate.new(inputs:, obligation_index: index, obligation:, left:, right:, operator:, binding_count: count)
          end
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
