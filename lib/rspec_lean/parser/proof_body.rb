# frozen_string_literal: true

module RSpecLean
  module Parser
    # Validate statement and expression shapes while retaining the original AST.
    module ProofBody
      private

      def validate_body(block, name, target)
        @method_name = name
        @target = target
        @assertion = false
        statements(block.body) if block.body
        unsupported(block) unless @assertion
      end

      def statements(node)
        unsupported(node) unless node.is_a?(Prism::StatementsNode)
        node.body.each do |statement|
          case statement
          when Prism::IfNode then guard(statement)
          when Prism::LocalVariableWriteNode then expression(statement.value)
          when Prism::CallNode then assertion(statement)
          else unsupported(statement)
          end
        end
      end

      def guard(node)
        expression(node.predicate)
        node.child_nodes.compact.drop(1).each do |branch|
          case branch
          when Prism::IfNode then guard(branch)
          when Prism::ElseNode then statements(branch.statements) if branch.statements
          else statements(branch)
          end
        end
      end

      def arguments(node)
        node.arguments&.arguments || []
      end

      def shape(node)
        unsupported(node) unless node.is_a?(Prism::CallNode) && !node.block && node.call_operator != "&."
        [node.receiver, node.name, *arguments(node)]
      end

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

      def compare(left, right)
        expression(left)
        expression(right)
      end

      def expression(node)
        case node
        when Prism::IntegerNode, Prism::TrueNode, Prism::FalseNode, Prism::LocalVariableReadNode then nil
        when Prism::AndNode, Prism::OrNode then compare(node.left, node.right)
        when Prism::ParenthesesNode then grouped(node)
        when Prism::CallNode then operation(node)
        else unsupported(node)
        end
      end

      def grouped(node)
        body = node.body
        unsupported(node) unless body.is_a?(Prism::StatementsNode) && body.body.one?
        expression(body.body.first)
      end

      def operation(node)
        case shape(node)
        in [Prism::CallNode => receiver, ^@method_name, *args] if instance?(receiver)
          args.each { |arg| expression(arg) }
        in [Prism::Node => left, :+ | :- | :* | :>= | :> | :< | :<= | :== | :!=, right]
          compare(left, right)
        in [Prism::Node => value, :abs | :-@ | :!] then expression(value)
        else unsupported(node)
        end
      end

      def instance?(node)
        case shape(node)
        in [nil, :subject] then true
        in [Prism::CallNode => receiver, :new] then shape(receiver) == [nil, :described_class]
        in [Prism::Node => receiver, :new] then constant(receiver) == @target || !@target
        else false
        end
      end
    end
  end
end
