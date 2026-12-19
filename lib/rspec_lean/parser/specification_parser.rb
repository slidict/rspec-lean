# frozen_string_literal: true

module RSpecLean
  module Parser
    # Match proof declarations at the opening delimiter of the captured block.
    class SpecificationParser < RubyParser
      include ProofBody

      GROUPS = %i[describe context example_group fdescribe fcontext xdescribe xcontext].freeze

      Proof = Data.define(:method_name, :parameters, :block_parameters, :body)

      def parse(line, method_parameters:, target_name: nil)
        call = unique(line, "proof block") { |node| declaration?(node, line) }
        name, types, target = declaration(call)
        names = block_names(call.block)
        unless types.keys == names && names == method_parameters
          raise SpecificationError, "#{@path}:#{line}: declared, block and method parameters must match in order"
        end

        reject_custom_subject(call) if call.name == :prove
        validate_body(call.block, name, target || target_name, names)
        Proof.new(name, types, names, call.block.body)
      end

      private

      def reject_custom_subject(call)
        nodes(nil).each do |group|
          next unless enclosing_group?(group, call)

          subject = custom_subject(group.block.body)
          next unless subject

          raise SpecificationError, "#{@path}:#{subject.location.start_line}: custom subjects are unsupported"
        end
      end

      def enclosing_group?(node, call)
        node.is_a?(Prism::CallNode) && GROUPS.include?(node.name) &&
          node.block.is_a?(Prism::BlockNode) && node.location.start_offset < call.location.start_offset &&
          node.location.end_offset >= call.location.end_offset
      end

      def custom_subject(body)
        stack = [body]
        while (node = stack.pop)
          next if node.is_a?(Prism::BlockNode)
          return node if node.is_a?(Prism::CallNode) && node.name == :subject && node.block

          stack.concat(node.child_nodes.compact)
        end
      end

      def declaration?(node, line)
        node.is_a?(Prism::CallNode) && %i[prove assert_proof].include?(node.name) &&
          node.block.is_a?(Prism::BlockNode) && node.block.location.start_line == line
      end

      def declaration(call)
        unsupported(call) if call.receiver
        args = arguments(call).dup
        target = constant(args.shift || call) if call.name == :assert_proof
        name = symbol(args.shift || call)
        types = parameters(args)
        args.each { |tag| call.name == :prove ? symbol(tag) : unsupported(tag) }
        [name, types, target]
      end

      def parameters(args)
        return {} unless args.last.is_a?(Prism::KeywordHashNode)

        args.pop.elements.each_with_object({}) do |pair, types|
          unsupported(pair) unless pair.is_a?(Prism::AssocNode)
          key = symbol(pair.key)
          unsupported(pair) if types.key?(key)
          types[key] = constant(pair.value)
        end
      end

      def symbol(node)
        unsupported(node) unless node.is_a?(Prism::SymbolNode)
        node.unescaped.to_sym
      end

      def constant(node)
        return node.location.slice if node.is_a?(Prism::ConstantReadNode)

        unsupported(node) unless node.is_a?(Prism::ConstantPathNode)
        constant(node.parent) if node.parent
        node.location.slice
      end

      def block_names(block)
        params = block.parameters
        return [] unless params

        unsupported(params) unless params.is_a?(Prism::BlockParametersNode) && params.locals.empty?
        return [] unless params.parameters

        params.parameters.child_nodes.compact.map do |param|
          unsupported(param) unless param.is_a?(Prism::RequiredParameterNode)
          param.name
        end
      end
    end
  end
end
