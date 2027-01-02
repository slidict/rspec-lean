# frozen_string_literal: true

module RSpecLean
  module Parser
    # Resolve only loaded constants. Never execute source, autoload or const_missing.
    module ReceiverCheck
      private

      def rspec?
        @proof_call.name == :prove
      end

      def target_receiver?(node)
        @kind == :singleton ? singleton_receiver?(node) : instance_receiver?(node)
      end

      def plain_call?(node)
        node.is_a?(Prism::CallNode) && !node.block && node.call_operator != "&."
      end

      def instance_receiver?(node)
        return false unless plain_call?(node)

        case [node.receiver, node.name, *arguments(node)]
        in [nil, :subject] then rspec?
        in [Prism::CallNode => receiver, :new] then described_class_call?(receiver)
        in [Prism::ConstantReadNode | Prism::ConstantPathNode => receiver, :new] then target_constant?(receiver)
        else false
        end
      end

      def singleton_receiver?(node)
        case node
        when Prism::CallNode then described_class_call?(node)
        when Prism::ConstantReadNode, Prism::ConstantPathNode then target_constant?(node, allow_module: true)
        else false
        end
      end

      def described_class_call?(node)
        rspec? && plain_call?(node) && node.receiver.nil? && node.name == :described_class && arguments(node).empty?
      end

      def target_constant?(receiver, allow_module: false)
        constant(receiver)
        return false unless @target

        actual = resolve_path(constant_name(receiver))
        expected = rspec? ? resolve_path("::#{@target.delete_prefix('::')}") : resolve_path(constant_name(@target))
        valid_type = Kernel.instance_method(:is_a?).bind_call(actual, allow_module ? Module : Class)
        valid_type && BasicObject.instance_method(:equal?).bind_call(actual, expected)
      end

      def resolve_path(path, nesting = nil)
        parts = path.delete_prefix("::").split("::")
        scopes = path.start_with?("::") ? [] : nesting || lexical_scopes
        first = parts.shift
        owner = lexical_owner(scopes, first)
        parts.reduce(lookup(owner, first)) { |parent, name| lookup(parent, name) }
      end

      def lexical_owner(scopes, first)
        owner = scopes.find { |scope| defined_here?(scope, first) } || scopes.first || Object
        ancestor_with(owner, first) || Object
      end

      def defined_here?(owner, name)
        Module.instance_method(:const_defined?).bind_call(owner, name, false)
      end

      def ancestor_with(owner, name)
        return owner if defined_here?(owner, name)

        Module.instance_method(:ancestors).bind_call(owner).find { |mod| defined_here?(mod, name) }
      end

      def lookup(owner, name)
        source = ancestor_with(owner, name)
        unsupported(@proof_call) if !source || Module.instance_method(:autoload?).bind_call(source, name, false)

        Module.instance_method(:const_get).bind_call(source, name, false)
      rescue TypeError, NameError
        unsupported(@proof_call)
      end

      def lexical_scopes
        scopes = []
        nodes(nil).each do |node|
          next unless enclosing?(node, @proof_call)

          unsupported(node) if node.is_a?(Prism::SingletonClassNode)
          next unless node.is_a?(Prism::ModuleNode) || node.is_a?(Prism::ClassNode)

          constant(node.constant_path)
          scopes.unshift(resolve_path(constant_name(node.constant_path), scopes))
        end
        scopes
      end
    end
  end
end
