# frozen_string_literal: true

require_relative "proof_assertions"
require_relative "proof_arrays"

module RSpecLean
  module Parser
    # Validate target call positional and keyword argument shapes.
    module CallArguments
      private

      # Ruby evaluates `recv.m = v` and `recv[k] = v` to v, not to the method result.
      def assignment_call?(node)
        node.name.end_with?("=") && !%i[== != <= >= ===].include?(node.name)
      end

      def validate_call_arguments(node, args)
        unsupported(node) if assignment_call?(node)
        return validate_positional_arguments(node, args) if @keyword_names.empty?

        keyword_hash = args.last
        unsupported(node) unless keyword_hash.is_a?(Prism::KeywordHashNode)
        validate_positional_arguments(node, args[0...-1])
        validate_keyword_arguments(node, keyword_hash)
      end

      def validate_positional_arguments(node, args)
        unsupported(node) unless args.size == @positional_arity
        args.each { |arg| expression(arg) }
      end

      def validate_keyword_arguments(node, keyword_hash)
        seen = collect_keyword_arguments(keyword_hash)
        unsupported(node) unless seen.size == @keyword_names.size && @keyword_names.all? { |key| seen.key?(key) }
      end

      def collect_keyword_arguments(keyword_hash)
        keyword_hash.elements.each_with_object({}) do |pair, seen|
          unsupported(pair) unless pair.is_a?(Prism::AssocNode)
          key = symbol(pair.key)
          unsupported(pair) if seen.key?(key)
          seen[key] = true
          expression(pair.value.is_a?(Prism::ImplicitNode) ? pair.value.value : pair.value)
        end
      end
    end

    # Validate statement and expression shapes while retaining the original AST.
    module ProofBody
      include ProofAssertions
      include CallArguments
      include ProofArrays

      private

      def validate_body(block, name, target, parameters)
        @positional_arity = parameters.size - @keyword_names.size
        @assigned = parameters.dup
        @method_name = name
        @target = target
        @assertion = false
        @block_parameters = []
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

      def expression(node)
        case node
        when Prism::LocalVariableReadNode then local_read(node)
        when Prism::IfNode then conditional(node)
        when Prism::AndNode, Prism::OrNode, Prism::ArrayNode then composite_expression(node)
        when Prism::ParenthesesNode then single_expression(node.body, node)
        when Prism::CallNode then operation(node)
        else literal(node)
        end
      end

      def literal(node)
        case node
        when Prism::IntegerNode, Prism::TrueNode, Prism::FalseNode, Prism::NilNode, Prism::StringNode then nil
        when Prism::InterpolatedStringNode then interpolation(node)
        when Prism::ConstantReadNode, Prism::ConstantPathNode then constant(node)
        else unsupported(node)
        end
      end

      def composite_expression(node)
        return array_expression(node) if node.is_a?(Prism::ArrayNode)

        unsupported(node) unless %w[&& ||].include?(node.operator)
        compare(node.left, node.right)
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
        return block_operation(node) if node.block

        case shape(node)
        in [Prism::Node => receiver, ^@method_name, *args] if target_receiver?(receiver)
          validate_call_arguments(node, args)
        in [Prism::Node => left, :+ | :- | :* | :/ | :% | :div | :modulo | :>= | :> | :< | :<= | :== | :!=, right]
          compare(left, right)
        in [Prism::Node => value, :abs | :-@ | :! | :zero? | :positive? | :negative? | :even? | :odd?]
          expression(value)
        in [Prism::Node => value, :clamp | :between?, low, high]
          [value, low, high].each { |part| expression(part) }
        in [Prism::ArrayNode => pair, :min | :max] if pair.elements.size == 2
          array_expression(pair)
        else array_operation(node)
        end
      end
    end
  end
end
