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
    Theorem = Data.define(:target, :parameters, :bindings, :obligations, :location, :conditions) do
      include Signature

      def initialize(conditions: [], **fields)
        super
      end

      def validate
        check(target.is_a?(Function), "expected a target function")
        check_list(bindings, Binding)
        check_list(obligations, Obligation)
        check(!obligations.empty?, "expected at least one obligation")
        scope = binding_scope
        check_obligations(scope)
        check_conditions(scope)
      end

      private

      def binding_scope
        scope = parameter_scope
        bindings.each do |binding|
          check(!scope.key?(binding.name), "duplicate binding #{binding.name}")
          binding.guard&.check_scope(scope, target)
          binding.value.check_scope(scope, target)
          scope[binding.name] = binding.value.type
        end
        scope
      end

      def check_obligations(scope)
        obligations.each do |obligation|
          obligation.guard&.check_scope(scope, target)
          obligation.claim.check_scope(scope, target)
        end
      end

      def check_conditions(scope)
        conditions.each do |condition|
          check(condition.is_a?(Expression) && condition.type == BOOLEAN, "expected a boolean condition")
          condition.check_scope(scope, target)
        end
      end
    end
  end
end
