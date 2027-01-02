# frozen_string_literal: true

require_relative "function"

module RSpecLean
  module IR
    Binding = Data.define(:name, :value, :location, :guard) do
      include Node

      def initialize(guard: nil, **fields)
        super(**fields, guard:)
      end

      def validate
        check_name(name)
        check(value.is_a?(Expression), "expected a binding value")
        check(guard.nil? || (guard.is_a?(Expression) && guard.type == BOOLEAN), "expected a boolean guard")
      end
    end

    # Each guard implies its claim under universal quantification.
    # A verifier must also establish guard satisfiability separately.
    Obligation = Data.define(:claim, :guard, :location) do
      include Node

      def initialize(guard: nil, **fields)
        super
      end

      def validate
        check(!claim.nil?, "missing claim")
        [claim, guard].compact.each do |expr|
          check(expr.is_a?(Expression) && expr.type == BOOLEAN, "expected a boolean expression")
        end
      end
    end

    # Conditions are the proof's branch conditions, each joined to its enclosing
    # guard. Ruby evaluates them even when their branches assert nothing.
    Theorem = Data.define(:target, :parameters, :bindings, :obligations, :location, :conditions, :order) do
      include Signature

      def initialize(conditions: [], order: nil, **fields)
        super
      end

      def validate
        check(target.is_a?(Function), "expected a target function")
        check_list(bindings, Binding)
        check_list(obligations, Obligation)
        check(!obligations.empty?, "expected at least one obligation")
        check_list(conditions, Expression)
        check_steps(parameter_scope)
      end

      # A partial operation can raise before a later statement is reached.
      # Keep source order across the three lists used by the prover.
      def steps
        return bindings + conditions + obligations unless order

        lists = { binding: bindings.reverse, condition: conditions.reverse, claim: obligations.reverse }
        order.map { |kind| lists.fetch(kind).pop }
      end

      private

      def check_steps(scope)
        check_order unless order.nil?
        steps.each { |step| check_step(step, scope) }
      end

      def check_order
        counts = { binding: bindings.size, condition: conditions.size, claim: obligations.size }
        check(order.is_a?(Array) && order.tally == counts.reject { |_, size| size.zero? }, "invalid proof order")
      end

      def check_binding(binding, scope)
        check(!scope.key?(binding.name), "duplicate binding #{binding.name}")
        binding.guard&.check_scope(scope, target)
        binding.value.check_scope(scope, target)
        scope[binding.name] = binding.value.type
      end

      def check_step(step, scope)
        case step
        when Binding then check_binding(step, scope)
        when Obligation
          step.guard&.check_scope(scope, target)
          step.claim.check_scope(scope, target)
        else
          check(step.type == BOOLEAN, "expected a boolean condition")
          step.check_scope(scope, target)
        end
      end
    end
  end
end
