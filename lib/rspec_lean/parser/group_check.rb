# frozen_string_literal: true

module RSpecLean
  module Parser
    # Only known RSpec groups establish independent subject scopes.
    module GroupCheck
      GROUPS = %i[describe context example_group fdescribe fcontext xdescribe xcontext].freeze
      EXAMPLES = %i[it specify example fit fspecify fexample xit xspecify xexample skip pending].freeze
      DEFERRED = (EXAMPLES + %i[before after around prepend_before append_after]).freeze
      SCOPED = (GROUPS + DEFERRED + [:prove]).freeze

      private

      def enclosing?(node, call)
        node.location.start_offset < call.location.start_offset && node.location.end_offset >= call.location.end_offset
      end

      def reject_custom_subject(call)
        nodes(nil).grep(Prism::CallNode).each do |node|
          reject_group(node) if configuration_call?(node)
          next unless wraps_proof?(node, call)
          next if DEFERRED.include?(node.name)

          reject_group(node) unless GROUPS.include?(node.name)
          check_block(node)
        end
      end

      def configuration_call?(node)
        case node
        in { name: :alias_example_group_to, receiver: Prism::CallNode[name: :configuration, receiver:] }
          rspec_constant?(receiver)
        in { name: :configure | :alias_example_group_to, receiver: }
          receiver.nil? || rspec_constant?(receiver)
        else false
        end
      end

      def rspec_constant?(node)
        case node
        in Prism::ConstantReadNode[name: :RSpec] then true
        in Prism::ConstantPathNode[parent: nil] then constant_name(node) == "::RSpec"
        else false
        end
      end

      def example_block?(node)
        node.is_a?(Prism::CallNode) && (EXAMPLES.include?(node.name) || node.name == :prove) && scoped?(node)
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
        when Prism::CallNode then check_call(node)
        when Prism::StatementsNode, Prism::ArrayNode, Prism::HashNode, Prism::KeywordHashNode,
             Prism::AssocNode, Prism::ConstantPathNode
          node.compact_child_nodes.each { |child| check_group(child) }
        when Prism::ConstantReadNode, Prism::StringNode, Prism::SymbolNode, Prism::IntegerNode,
             Prism::TrueNode, Prism::FalseNode, Prism::NilNode, nil then nil
        else check_helper(node)
        end
      end

      def check_helper(node)
        reject_group(node) unless node.is_a?(Prism::DefNode)
        reject_group(node) if node.receiver || %i[subject described_class].include?(node.name)
      end

      def check_call(node)
        check_group(node.receiver)
        return if node.equal?(@proof_call)
        return check_let(node) if %i[let let!].include?(node.name)

        arguments(node).each { |arg| check_group(arg) }
        return if scoped?(node)

        check_setup_block(node)
      end

      def scoped?(node)
        return false if node.receiver
        return true if EXAMPLES.include?(node.name) && !node.block

        SCOPED.include?(node.name) && node.block.is_a?(Prism::BlockNode)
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
