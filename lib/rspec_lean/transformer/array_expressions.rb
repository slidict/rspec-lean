# frozen_string_literal: true

module RSpecLean
  module Transformer
    # Array literals, array methods and the blocks of map, select and the others.
    # Only methods that build a new value are accepted: no destructive method,
    # no index and nothing that can return nil.
    module ArrayExpressions
      # Methods spelled two ways: both mean the same operation.
      ALIASES = { size: :length, filter: :select, div: :/, modulo: :% }.freeze

      def bind_block_parameter(name)
        @scope = @scope.merge(name => IR::INTEGER)
        @block_depth += 1
      end

      private

      def array(node)
        reject_node(node) if node.elements.any?(Prism::SplatNode)
        IR::ArrayLiteral.new(node.elements.map { |element| transform(element) }, location(node))
      end

      def send_operation(node, name, receiver, args)
        reject_node(node) unless IR::SENDS.key?(name) && args.size == IR::SENDS.fetch(name).first.size
        IR::Send.new(name, receiver, args.map { |arg| transform(arg) }, location(node))
      end

      def pair_extremum?(node, args)
        args.empty? && IR::MIN_MAX.include?(node.name) &&
          node.receiver.is_a?(Prism::ArrayNode) && node.receiver.elements.size == 2
      end

      def pair_extremum(node)
        reject_node(node.receiver) if node.receiver.elements.any?(Prism::SplatNode)
        left, right = node.receiver.elements.map { |element| transform(element) }
        IR::Binary.new(node.name, left, right, location(node))
      end

      # `array.map { |x| expression }` and its relatives: one plain block parameter
      # and a body of one expression, so the block cannot assign to anything outside.
      def iteration(node)
        name = ALIASES.fetch(node.name, node.name)
        reject_node(node) unless iteration?(node, name)
        parameter = block_parameter(node.block)
        IR::Iteration.new(name, transform(node.receiver), parameter, iteration_body(node.block, parameter),
                          location(node))
      end

      def iteration_body(block, parameter)
        nested = dup
        nested.bind_block_parameter(parameter)
        nested.single(block.body, block)
      end

      # A proof renames a local that would clash with another name. A block parameter
      # spelled like such a new name would capture it, so the block is rejected.
      def captures?(parameter)
        @scope.any? { |key, value| value.is_a?(IR::Variable) && value.name == parameter && key != parameter }
      end

      def iteration?(node, name)
        IR::ITERATIONS.key?(name) && node.receiver && node.arguments.nil? && node.call_operator != "&." &&
          node.block.is_a?(Prism::BlockNode)
      end

      def block_parameter(block)
        name = plain_parameter(block)
        reject_node(block) if captures?(name)
        name
      end

      def plain_parameter(block)
        list = block.parameters
        reject_node(block) unless list.is_a?(Prism::BlockParametersNode) && list.locals.empty?
        required = list.parameters&.compact_child_nodes
        reject_node(block) unless required&.one? && required.first.is_a?(Prism::RequiredParameterNode)
        required.first.name
      end
    end
  end
end
