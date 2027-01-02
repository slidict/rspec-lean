# frozen_string_literal: true

require_relative "values"

module RSpecLean
  module IR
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

    # The type each unary operator returns.
    UNARY = {
      :-@ => INTEGER, abs: INTEGER, :! => BOOLEAN,
      zero?: BOOLEAN, positive?: BOOLEAN, negative?: BOOLEAN, even?: BOOLEAN, odd?: BOOLEAN,
      length: INTEGER, sum: INTEGER, empty?: BOOLEAN, reverse: INTEGER_ARRAY
    }.freeze
    INTEGER_PREDICATES = %i[zero? positive? negative? even? odd?].freeze
    ARRAY_UNARY = %i[length sum empty? reverse].freeze
    ARITHMETIC = %i[+ - * / %].freeze
    MIN_MAX = %i[min max].freeze
    COMPARISONS = %i[== != < <= > >=].freeze
    LOGICAL = %i[&& ||].freeze

    BINARY = (ARITHMETIC + MIN_MAX + COMPARISONS + LOGICAL).freeze

    Unary = Data.define(:operator, :argument, :location) do
      include Expression

      def type = UNARY.fetch(operator)

      def validate
        check(UNARY.key?(operator), "unsupported unary operator")
        expected = if ARRAY_UNARY.include?(operator)
                     INTEGER_ARRAY
                   elsif INTEGER_PREDICATES.include?(operator)
                     INTEGER
                   else
                     type
                   end
        operand(argument, expected)
      end
    end

    Binary = Data.define(:operator, :left, :right, :location) do
      include Expression

      def initialize(operator:, left:, right:, **kwargs)
        left, right = IR.align(left, right) if %i[== !=].include?(operator)
        super
      end

      # `+` keeps its operand type: Integers add, and Strings and Integer arrays concatenate.
      def type = (ARITHMETIC + MIN_MAX).include?(operator) ? left.type : BOOLEAN

      def validate
        check(BINARY.include?(operator), "unsupported binary operator")
        operand(left)
        operand(right, left.type)
        return if value_operation?(left.type)

        operand(left, LOGICAL.include?(operator) ? BOOLEAN : INTEGER)
      end

      private

      def value_operation?(type)
        return RESULTS.include?(type) if %i[== !=].include?(operator)

        operator == :+ && [STRING, INTEGER_ARRAY].include?(type)
      end
    end

    Conditional = Data.define(:condition, :consequent, :alternative, :location) do
      include Expression

      def initialize(condition:, consequent:, alternative:, **kwargs)
        consequent, alternative = IR.align(consequent, alternative)
        super
      end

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
