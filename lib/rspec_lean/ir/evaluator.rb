# frozen_string_literal: true

require "rbconfig/sizeof"
require_relative "theorem"

module RSpecLean
  module IR
    # Pure evaluation of Array-of-Integer IR nodes.
    module ArrayEvaluator
      MIN_FETCH_INDEX = RbConfig::LIMITS.fetch("LONG_MIN")
      MAX_FETCH_INDEX = RbConfig::LIMITS.fetch("LONG_MAX")

      module_function

      def evaluate_send(expr, env, target)
        receiver = Evaluator.evaluate(expr.receiver, env, target)
        args = expr.arguments.map { |arg| Evaluator.evaluate(arg, env, target) }
        return receiver.include?(args.first) if expr.name == :include?
        return evaluate_fetch(receiver, args[0], args[1]) if expr.name == :fetch

        raise ArgumentError, "unsupported array send #{expr.name.inspect}"
      end

      def evaluate_fetch(receiver, index, default)
        if index < MIN_FETCH_INDEX || index > MAX_FETCH_INDEX
          raise RangeError, "index #{index} out of signed long range"
        end

        position = index.negative? ? index + receiver.length : index
        position >= 0 && position < receiver.length ? receiver[position] : default
      end

      def evaluate_iteration(expr, env, target)
        receiver = Evaluator.evaluate(expr.receiver, env, target)
        apply_iteration(expr.name, receiver) do |element|
          Evaluator.evaluate(expr.body, env.merge(expr.parameter => element), target)
        end
      end

      def apply_iteration(name, receiver, &block)
        case name
        when :map then receiver.map(&block)
        when :select then receiver.select(&block)
        when :reject then receiver.reject(&block)
        when :count then receiver.count(&block)
        when :any? then receiver.any?(&block)
        when :all? then receiver.all?(&block)
        else raise ArgumentError, "unsupported array iteration #{name.inspect}"
        end
      end
    end

    # Pure evaluator for typed IR expressions. Evaluates methods and claims
    # directly from IR without instantiating target classes or invoking user
    # Ruby methods.
    module Evaluator
      UNARY_OPS = {
        :-@ => :-@, abs: :abs, :! => :!,
        length: :length, sum: :sum, empty?: :empty?, reverse: :reverse
      }.freeze
      BINARY_OPS = %i[+ - * == != < <= > >=].to_h { |op| [op, op] }.freeze

      module_function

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
          env[binding.name] = evaluate(binding.value, env, theorem.target)
        end
        env
      end

      # Returns [holds, left_value, right_value, operator].
      def evaluate_claim(claim, env, target = nil)
        if claim.is_a?(Binary) && COMPARISONS.include?(claim.operator)
          left = evaluate(claim.left, env, target)
          right = evaluate(claim.right, env, target)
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
        when Send then ArrayEvaluator.evaluate_send(expr, env, target)
        when Iteration then ArrayEvaluator.evaluate_iteration(expr, env, target)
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

      def evaluate_call(expr, env, target)
        raise ArgumentError, "missing target function for call #{expr.name}" unless target

        args = expr.arguments.map { |arg| evaluate(arg, env, target) }
        call_env = target.parameters.zip(args).to_h { |param, value| [param.name, value] }
        evaluate(target.body, call_env, nil)
      end

      def evaluate_unary(expr, env, target)
        op = UNARY_OPS.fetch(expr.operator) do
          raise ArgumentError, "unsupported unary operator #{expr.operator.inspect}"
        end
        evaluate(expr.argument, env, target).public_send(op)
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
        left.public_send(op, right)
      end
    end
  end
end
