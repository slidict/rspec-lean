# frozen_string_literal: true

require_relative "theorem"

module RSpecLean
  module IR
    # Raised when Integer#clamp(min, max) is evaluated with min > max.
    class ClampBoundsError < ArgumentError; end

    # Pure evaluation of Send and Iteration IR nodes.
    module ArrayEvaluator
      BLOCK_OPS = ITERATIONS.keys.to_h { |op| [op, op.to_proc] }.freeze

      def evaluate_send(expr, env, target)
        receiver = evaluate(expr.receiver, env, target)
        args = expr.arguments.map { |arg| evaluate(arg, env, target) }
        case expr.name
        when :include? then receiver.include?(args.first)
        # Use the checked core operation, including the host's signed long conversion.
        when :fetch then receiver.fetch(*args)
        when :clamp then evaluate_clamp(receiver, *args)
        when :between? then receiver.between?(*args)
        else raise ArgumentError, "unsupported send #{expr.name.inspect}"
        end
      end

      def evaluate_clamp(receiver, low, high)
        raise ClampBoundsError, "min argument must be less than or equal to max argument" if low > high

        receiver.clamp(low, high)
      end

      def evaluate_iteration(expr, env, target)
        receiver = evaluate(expr.receiver, env, target)
        BLOCK_OPS.fetch(expr.name).call(receiver) do |element|
          evaluate(expr.body, env.merge(expr.parameter => element), target)
        end
      end
    end

    # Pure evaluator for typed IR expressions. Evaluates methods and claims
    # directly from IR without instantiating target classes or invoking user
    # Ruby methods.
    module Evaluator
      include ArrayEvaluator
      extend ArrayEvaluator

      module_function

      UNARY_OPS = UNARY.keys.to_h { |op| [op, op.to_proc] }.freeze
      BINARY_OPS = (ARITHMETIC + COMPARISONS).to_h { |op| [op, op.to_proc] }.merge(
        min: ->(left, right) { [left, right].min },
        max: ->(left, right) { [left, right].max }
      ).freeze

      def evaluate(expr, env, target = nil)
        case expr
        when Literal then expr.value
        when Lift then evaluate(expr.argument, env, target)
        when Variable then env.fetch(expr.name)
        when Unary then evaluate_unary(expr, env, target)
        when Binary then evaluate_binary(expr, env, target)
        else evaluate_compound(expr, env, target)
        end
      end

      def evaluate_bindings(theorem, inputs)
        env = inputs.dup
        theorem.bindings.each do |binding|
          next if binding.guard && !evaluate(binding.guard, env, theorem.target)

          env[binding.name] = evaluate(binding.value, env, theorem.target)
        end
        env
      end

      # Returns [holds, left_value, right_value, operator].
      def evaluate_claim(claim, env, target = nil)
        if claim.is_a?(Binary) && COMPARISONS.include?(claim.operator)
          left, right = evaluate_arguments([claim.left, claim.right], env, target)
          [apply_binary(claim.operator, left, right), left, right, claim.operator]
        else
          holds = evaluate(claim, env, target)
          [holds, holds, true, :==]
        end
      end

      def evaluate_compound(expr, env, target)
        case expr
        when Conditional then evaluate_conditional(expr, env, target)
        when Let then evaluate_let(expr, env, target)
        when Call then evaluate_call(expr, env, target)
        when ArrayLiteral then expr.elements.map { |element| evaluate(element, env, target) }
        when Send then evaluate_send(expr, env, target)
        when Iteration then evaluate_iteration(expr, env, target)
        else raise ArgumentError, "unsupported IR node #{expr.class}"
        end
      end

      def evaluate_conditional(expr, env, target)
        branch = evaluate(expr.condition, env, target) ? expr.consequent : expr.alternative
        evaluate(branch, env, target)
      end

      def evaluate_let(expr, env, target)
        value = evaluate(expr.value, env, target)
        evaluate(expr.body, env.merge(expr.name => value), target)
      end

      # Keyword arguments are stored in parameter order and assert_equal
      # stores the actual value first. Evaluate in Ruby source order so the
      # first exception wins, then restore the canonical order for comparison.
      def evaluate_arguments(arguments, env, target)
        return arguments.map { |arg| evaluate(arg, env, target) } unless arguments.all?(&:location)

        values = Array.new(arguments.size)
        source_order(arguments).each { |index| values[index] = evaluate(arguments[index], env, target) }
        values
      end

      def source_order(arguments)
        arguments.each_index.sort_by do |index|
          loc = arguments[index].location
          [loc.line, loc.column]
        end
      end

      def evaluate_call(expr, env, target)
        raise ArgumentError, "missing target function for call #{expr.name}" unless target

        args = evaluate_arguments(expr.arguments, env, target)
        call_env = target.parameters.zip(args).to_h { |param, value| [param.name, value] }
        evaluate(target.body, call_env, nil)
      end

      def evaluate_unary(expr, env, target)
        op = UNARY_OPS.fetch(expr.operator) do
          raise ArgumentError, "unsupported unary operator #{expr.operator.inspect}"
        end
        op.call(evaluate(expr.argument, env, target))
      end

      def evaluate_binary(expr, env, target)
        left = evaluate(expr.left, env, target)
        return left && evaluate(expr.right, env, target) if expr.operator == :"&&"
        return left || evaluate(expr.right, env, target) if expr.operator == :"||"

        apply_binary(expr.operator, left, evaluate(expr.right, env, target))
      end

      def apply_binary(operator, left, right)
        op = BINARY_OPS.fetch(operator) do
          raise ArgumentError, "unsupported binary operator #{operator.inspect}"
        end
        op.call(left, right)
      end
    end
  end
end
