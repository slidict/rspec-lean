# frozen_string_literal: true

module RSpecLean
  module Parser
    # Syntax of array expressions in proof blocks: the same shapes the transformer
    # accepts in method bodies.
    module ProofArrays
      ITERATIONS = %i[map select filter reject count any? all?].freeze

      private

      # Locals of the proof block are one scope further out for each enclosing block.
      def local_read(node)
        known = @assigned.include?(node.name) || @block_parameters.include?(node.name)
        unsupported(node) unless node.depth <= @block_parameters.size && known
      end

      def array_expression(node)
        unsupported(node) if node.elements.any?(Prism::SplatNode)
        node.elements.each { |element| expression(element) }
      end

      def array_operation(node)
        case shape(node)
        in [Prism::Node => value, :length | :size | :sum | :empty? | :reverse] then expression(value)
        in [Prism::Node => value, :include?, element] then compare(value, element)
        in [Prism::Node => value, :fetch, index, default] then [value, index, default].each { |part| expression(part) }
        else unsupported(node)
        end
      end

      # array.map { |x| expression } and the other iterations: one plain
      # parameter and one expression as the body.
      def block_operation(node)
        unsupported(node) unless iteration?(node)

        expression(node.receiver)
        @block_parameters.push(block_parameter(node.block))
        single_expression(node.block.body, node.block)
        @block_parameters.pop
      end

      def iteration?(node)
        node.block.is_a?(Prism::BlockNode) && node.call_operator != "&." && !node.arguments && node.receiver &&
          ITERATIONS.include?(node.name)
      end

      def block_parameter(block)
        list = block.parameters
        unsupported(block) unless list.is_a?(Prism::BlockParametersNode) && list.locals.empty?
        required = list.parameters&.compact_child_nodes
        unsupported(block) unless required&.one? && required.first.is_a?(Prism::RequiredParameterNode)
        required.first.name
      end
    end
  end
end
