# frozen_string_literal: true

require_relative "group_check"
require_relative "receiver_check"

module RSpecLean
  module Parser
    # Match proof declarations at the opening delimiter of the captured block.
    class SpecificationParser < RubyParser
      include ProofBody
      include GroupCheck
      include ReceiverCheck

      Proof = Data.define(:method_name, :parameters, :block_parameters, :body)

      def parse(line, method_parameters:, target_name: nil, kind: :instance, keyword_parameters: [])
        call = unique(line, "proof block") { |node| declaration?(node, line) }
        @proof_call = call
        @kind = kind
        @keyword_names = keyword_parameters
        name, types, target, declared_kind = declaration(call)
        unsupported(call) unless declared_kind == kind
        names = verified_names(call, types, method_parameters, line)
        reject_custom_subject(call) if rspec?
        validate_body(call.block, name, target || target_name, names)
        Proof.new(name, types, names, call.block.body)
      end

      private

      def verified_names(call, types, method_parameters, line)
        names = block_names(call.block)
        return names if types.keys == names && names == method_parameters

        raise SpecificationError, "#{@path}:#{line}: declared, block and method parameters must match in order"
      end

      def declaration?(node, line)
        node.is_a?(Prism::CallNode) && %i[prove assert_proof].include?(node.name) &&
          node.block.is_a?(Prism::BlockNode) && node.block.location.start_line == line
      end

      def declaration(call)
        unsupported(call) if call.receiver
        args = arguments(call).dup
        target = target_node(args.shift || call) unless rspec?
        name, kind = method_selector(args.shift || call)
        types = parameters(args)
        args.each { |tag| call.name == :prove ? symbol(tag) : unsupported(tag) }
        [name, types, target, kind]
      end

      def method_selector(node)
        case node
        when Prism::SymbolNode then symbol_selector(node)
        when Prism::StringNode then string_selector(node)
        else unsupported(node)
        end
      end

      def symbol_selector(node)
        name = node.unescaped.to_sym
        unsupported(node) if name.empty? || name.start_with?(".")
        [name, :instance]
      end

      def string_selector(node)
        raw = node.unescaped
        unsupported(node) unless raw.start_with?(".") && raw.bytesize > 1 && !raw.match?(/\s/)
        [raw.delete_prefix(".").to_sym, :singleton]
      end

      def target_node(node)
        constant(node)
        node
      end

      def parameters(args)
        return {} unless args.last.is_a?(Prism::KeywordHashNode)

        args.pop.elements.each_with_object({}) do |pair, types|
          unsupported(pair) unless pair.is_a?(Prism::AssocNode)
          key = symbol(pair.key)
          unsupported(pair) if types.key?(key)
          types[key] = type_reference(pair.value)
        end
      end

      # A constant, or `[Constant]` for an Array of it as a one-element list.
      def type_reference(node)
        return constant(node) unless node.is_a?(Prism::ArrayNode)

        unsupported(node) unless node.elements.one? && node.opening_loc
        [constant(node.elements.first)]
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

      # Prism 0.19 raises on ConstantPathNode#full_name for leading "::" and
      # exposes #child rather than #name before Prism 0.28.
      def constant_name(node)
        return node.name.to_s if node.is_a?(Prism::ConstantReadNode)

        name = node.respond_to?(:name) ? node.name : node.child.name
        prefix = node.parent ? constant_name(node.parent) : ""
        "#{prefix}::#{name}"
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
