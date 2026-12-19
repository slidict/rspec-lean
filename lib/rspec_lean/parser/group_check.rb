# frozen_string_literal: true

module RSpecLean
  module Parser
    # Only known RSpec groups establish independent subject scopes.
    module GroupCheck
      GROUPS = %i[describe context example_group fdescribe fcontext xdescribe xcontext].freeze
      DEFERRED = %i[it specify example before after around prepend_before append_after].freeze

      SCOPED = (GROUPS + DEFERRED).freeze

      private

      def enclosing?(node, call)
        node.location.start_offset < call.location.start_offset && node.location.end_offset >= call.location.end_offset
      end

      def reject_custom_subject(call)
        nodes(nil).grep(Prism::CallNode).each do |node|
          reject_group(node) if %i[alias_example_group_to configure].include?(node.name)
          next unless wraps_proof?(node, call)
          next if DEFERRED.include?(node.name)

          reject_group(node) unless GROUPS.include?(node.name)
          check_block(node)
        end
      end

      def wraps_proof?(node, call)
        node.block.is_a?(Prism::BlockNode) && enclosing?(node.block, call)
      end

      def reject_group(node)
        raise SpecificationError,
              "#{@path}:#{node.location.start_line}: custom subjects or unknown groups are unsupported"
      end

      def check_block(node)
        block_names(node.block)
        check_group(node.block.body)
      end

      def check_group(node)
        case node
        when Prism::StatementsNode then node.body.each { |child| check_group(child) }
        when Prism::CallNode then check_call(node)
        when Prism::ArrayNode then node.elements.each { |item| check_group(item) }
        when Prism::ConstantReadNode, Prism::StringNode, Prism::SymbolNode, Prism::IntegerNode, nil then nil
        else check_helper(node)
        end
      end

      def check_helper(node)
        reject_group(node) unless node.is_a?(Prism::DefNode)
        reject_group(node) if node.receiver || %i[subject described_class].include?(node.name)
      end

      def check_call(node)
        check_group(node.receiver)
        return parse_declaration(node) if node.name == :prove
        return check_let(node) if %i[let let!].include?(node.name)

        arguments(node).each { |arg| check_group(arg) }
        return if scoped?(node)

        check_setup_block(node)
      end

      def scoped?(node)
        SCOPED.include?(node.name) && !node.receiver && node.block.is_a?(Prism::BlockNode)
      end

      def check_let(node)
        args = arguments(node)
        reject_group(node) unless args.one? && node.block.is_a?(Prism::BlockNode) && !node.receiver
        name = args.first
        reject_group(node) unless name.is_a?(Prism::SymbolNode) || name.is_a?(Prism::StringNode)
        reject_group(node) if %w[subject described_class].include?(name.unescaped)
      end

      def check_setup_block(node)
        reject_group(node) unless %i[each class_exec class_eval module_exec module_eval].include?(node.name)
        reject_group(node) unless node.block.is_a?(Prism::BlockNode)
        check_block(node)
      end
    end
  end
end
