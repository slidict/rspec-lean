# frozen_string_literal: true

require_relative "proof_assertions"

module RSpecLean
  module Parser
    # Validate statement and expression shapes while retaining the original AST.
    module ProofBody
      include ProofAssertions

      private

      def validate_body(block, name, target, parameters)
        @arity = parameters.size
        @assigned = parameters.dup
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
          when Prism::LocalVariableWriteNode then assign(statement)
          when Prism::CallNode then assertion(statement)
          else unsupported(statement)
          end
        end
      end

      def assign(node)
        unsupported(node) unless node.depth.zero?
        expression(node.value)
        @assigned |= [node.name]
      end

      def guard(node)
        expression(node.predicate)
        incoming = @assigned
        statements(node.statements) if node.statements
        positive = @assigned
        @assigned = incoming
        alternative(else_branch(node))
        @assigned &= positive
      end

      def else_branch(node)
        # Older Prism versions call the subsequent branch consequent.
        node.respond_to?(:subsequent) ? node.subsequent : node.consequent
      end

      def alternative(branch)
        case branch
        when Prism::IfNode then guard(branch)
        when Prism::ElseNode then statements(branch.statements) if branch.statements
        end
      end

      def arguments(node)
        node.arguments&.arguments || []
      end

      def shape(node)
        unsupported(node) unless node.is_a?(Prism::CallNode) && !node.block && node.call_operator != "&."
        [node.receiver, node.name, *arguments(node)]
      end

      def compare(left, right)
        expression(left)
        expression(right)
      end

      def expression(node)
        case node
        when Prism::IntegerNode, Prism::TrueNode, Prism::FalseNode then nil
        when Prism::LocalVariableReadNode then local_read(node)
        when Prism::IfNode then conditional(node)
        when Prism::AndNode, Prism::OrNode then compare(node.left, node.right)
        when Prism::ParenthesesNode then single_expression(node.body, node)
        when Prism::CallNode then operation(node)
        else unsupported(node)
        end
      end

      def local_read(node)
        unsupported(node) unless node.depth.zero? && @assigned.include?(node.name)
      end

      def conditional(node)
        branch = else_branch(node)
        unsupported(node) unless branch.is_a?(Prism::ElseNode)
        expression(node.predicate)
        single_expression(node.statements, node)
        single_expression(branch.statements, node)
      end

      def single_expression(body, node)
        unsupported(node) unless body.is_a?(Prism::StatementsNode) && body.body.one?
        expression(body.body.first)
      end

      def operation(node)
        case shape(node)
        in [Prism::CallNode => receiver, ^@method_name, *args] if instance?(receiver)
          unsupported(node) unless args.size == @arity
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
        in [Prism::Node => receiver, :new] then constant(receiver) == @target
        else false
        end
      end
    end
  end
end
