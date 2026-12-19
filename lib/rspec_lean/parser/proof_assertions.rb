# frozen_string_literal: true

module RSpecLean
  module Parser
    # Validate the assertion forms accepted by both test adapters.
    module ProofAssertions
      private

      def assertion(node)
        case shape(node)
        in [nil, :assert, value] then expression(value)
        in [nil, :assert_equal, left, right] then compare(left, right)
        in [nil, :assert_operator, left, op, right] then operator(left, symbol(op), right, node)
        in [Prism::CallNode => receiver, :to, matcher] then expectation(receiver, matcher)
        else unsupported(node)
        end
        @assertion = true
      end

      def expectation(receiver, matcher)
        unsupported(receiver) unless shape(receiver) == [nil, :expect, arguments(receiver).first]
        actual = arguments(receiver).first
        case shape(matcher)
        in [nil, :eq, expected] then compare(actual, expected)
        in [Prism::CallNode => be, op, expected] if shape(be) == [nil, :be]
          operator(actual, op, expected, matcher)
        else unsupported(matcher)
        end
      end

      def operator(left, operator_name, right, node)
        unsupported(node) unless %i[>= > < <= ==].include?(operator_name)
        compare(left, right)
      end
    end
  end
end
