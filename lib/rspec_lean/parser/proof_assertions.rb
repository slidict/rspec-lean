# frozen_string_literal: true

module RSpecLean
  module Parser
    # Validate the assertion forms accepted by both test adapters.
    module ProofAssertions
      private

      def compare(left, right)
        expression(left)
        expression(right)
      end

      def interpolation(node)
        node.parts.each do |part|
          next if part.is_a?(Prism::StringNode)

          unsupported(part) unless part.is_a?(Prism::EmbeddedStatementsNode)
          single_expression(part.statements, part)
        end
      end

      def assertion(node)
        case shape(node)
        in [nil, :assert | :assert_nil, value] then expression(value)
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
        in [nil, :be_nil] | [nil, :be, Prism::TrueNode | Prism::FalseNode | Prism::NilNode]
          expression(actual)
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
