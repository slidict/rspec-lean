# frozen_string_literal: true

require_relative "types"

module RSpecLean
  module IR
    # Expressions expose their inferred type and can be checked in a lexical scope.
    module Expression
      include Node

      def check_scope(scope, target)
        to_h.each_value do |child|
          child.check_scope(scope, target) if child.is_a?(Expression)
        end
      end

      private

      def operand(expr, expected = nil)
        check(expr.is_a?(Expression), "expected an expression")
        check(expr.type == expected, "expected #{expected}") if expected
      end
    end

    Literal = Data.define(:value, :location) do
      include Expression

      def type = INTEGER

      def validate
        check(value.is_a?(Integer), "expected an integer literal")
      end
    end

    Variable = Data.define(:name, :type, :location) do
      include Expression

      def validate
        check_name(name)
        check_type(type)
      end

      def check_scope(scope, _target)
        check(scope[name] == type, "unbound or mistyped variable #{name}")
      end
    end

    UNARY = { :-@ => INTEGER, abs: INTEGER, :! => BOOLEAN }.freeze
    ARITHMETIC = %i[+ - *].freeze
    COMPARISONS = %i[== != < <= > >=].freeze
    LOGICAL = %i[&& ||].freeze

    Unary = Data.define(:operator, :argument, :location) do
      include Expression

      def type = UNARY.fetch(operator)

      def validate
        check(UNARY.key?(operator), "unsupported unary operator")
        operand(argument, type)
      end
    end

    Binary = Data.define(:operator, :left, :right, :location) do
      include Expression

      def type = ARITHMETIC.include?(operator) ? INTEGER : BOOLEAN

      def validate
        check((ARITHMETIC + COMPARISONS + LOGICAL).include?(operator), "unsupported binary operator")
        expected = LOGICAL.include?(operator) ? BOOLEAN : INTEGER
        operand(left, expected)
        operand(right, expected)
      end
    end

    Conditional = Data.define(:condition, :consequent, :alternative, :location) do
      include Expression

      def type = consequent.type

      def validate
        operand(condition, BOOLEAN)
        operand(consequent)
        operand(alternative, consequent.type)
      end
    end

    Call = Data.define(:name, :arguments, :type, :location) do
      include Expression

      def validate
        check_name(name)
        check_list(arguments, Expression)
        check_type(type)
      end

      def check_scope(scope, target)
        check(target, "calls are unsupported in function bodies")
        check_signature(target)
        arguments.each { |arg| arg.check_scope(scope, target) }
      end

      private

      def check_signature(target)
        check(name == target.name, "wrong target method")
        check(arguments.map(&:type) == target.parameters.map(&:type), "invalid argument types")
        check(type == target.body.type, "invalid return type")
      end
    end

    Let = Data.define(:name, :value, :body, :location) do
      include Expression

      def type = body.type

      def validate
        check_name(name)
        operand(value)
        operand(body)
      end

      def check_scope(scope, target)
        value.check_scope(scope, target)
        body.check_scope(scope.merge(name => value.type), target)
      end
    end
  end
end
