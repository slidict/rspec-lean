# frozen_string_literal: true

require_relative "expressions"

module RSpecLean
  module IR
    # Methods with positional arguments: name => [argument types, result type].
    ARRAY_SENDS = {
      include?: [[INTEGER].freeze, BOOLEAN],
      fetch: [[INTEGER, INTEGER].freeze, INTEGER]
    }.transform_values(&:freeze).freeze
    INTEGER_SENDS = {
      clamp: [[INTEGER, INTEGER].freeze, INTEGER],
      between?: [[INTEGER, INTEGER].freeze, BOOLEAN]
    }.transform_values(&:freeze).freeze
    SENDS = ARRAY_SENDS.merge(INTEGER_SENDS).freeze
    # Array methods taking a block over one Integer element: name => [block result type, result type].
    ITERATIONS = {
      map: [INTEGER, INTEGER_ARRAY],
      select: [BOOLEAN, INTEGER_ARRAY],
      reject: [BOOLEAN, INTEGER_ARRAY],
      count: [BOOLEAN, INTEGER],
      any?: [BOOLEAN, BOOLEAN],
      all?: [BOOLEAN, BOOLEAN]
    }.transform_values(&:freeze).freeze

    # An Array literal such as [1, x]. The empty literal is an empty Integer array.
    ArrayLiteral = Data.define(:elements, :location) do
      include Expression

      def type = INTEGER_ARRAY

      def validate
        check_list(elements, Expression)
        elements.each { |element| operand(element, INTEGER) }
      end
    end

    # A method call with positional arguments, such as include?, fetch, clamp or between?.
    Send = Data.define(:name, :receiver, :arguments, :location) do
      include Expression

      def type = SENDS.fetch(name).last

      def validate
        check(SENDS.key?(name), "unsupported method")
        operand(receiver, INTEGER_SENDS.key?(name) ? INTEGER : INTEGER_ARRAY)
        check_list(arguments, Expression)
        check_arguments(SENDS.fetch(name).first)
      end

      private

      def check_arguments(expected)
        check(arguments.size == expected.size, "wrong number of arguments")
        arguments.zip(expected) { |argument, type| operand(argument, type) }
      end
    end

    # A method taking a one-parameter block over the elements, such as map or select.
    # The parameter is an Integer visible only in the body.
    Iteration = Data.define(:name, :receiver, :parameter, :body, :location) do
      include Expression

      def type = ITERATIONS.fetch(name).last

      def validate
        check(ITERATIONS.key?(name), "unsupported iteration")
        check_name(parameter)
        operand(receiver, INTEGER_ARRAY)
        operand(body, ITERATIONS.fetch(name).first)
      end

      def check_scope(scope, target)
        receiver.check_scope(scope, target)
        body.check_scope(scope.merge(parameter => INTEGER), target)
      end
    end
  end
end
