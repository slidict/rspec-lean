# frozen_string_literal: true

module RSpecLean
  module Analyzer
    # Resolves already-loaded Integer and plain UTF-8 String constants in a fixed
    # lexical nesting without triggering autoload or const_missing.
    class ConstantResolver
      CONST_DEFINED = Module.instance_method(:const_defined?)
      CONST_GET = Module.instance_method(:const_get)
      AUTOLOAD = Module.instance_method(:autoload?)
      ANCESTORS = Module.instance_method(:ancestors)
      SINGLETON_METHODS = Object.instance_method(:singleton_methods)
      INSTANCE_OF = Kernel.instance_method(:instance_of?)
      SINGLETON_CLASS = Kernel.instance_method(:singleton_class)
      UNRESOLVED = Object.new.freeze

      def self.for_node(root, target_node, allow_singleton: false)
        scopes = []
        valid = collect_scopes(root, target_node, scopes, allow_singleton:)
        valid ? new(scopes) : nil
      end

      def self.static_path(node)
        case node
        when Prism::ConstantReadNode then node.name.to_s
        when Prism::ConstantPathNode
          name = node.respond_to?(:name) ? node.name : node.child.name
          return "::#{name}" unless node.parent

          prefix = static_path(node.parent)
          prefix ? "#{prefix}::#{name}" : nil
        end
      end

      def self.collect_scopes(root, target_node, scopes, allow_singleton:)
        stack = [root]
        until stack.empty?
          node = stack.pop
          next unless node.equal?(root) || enclosing?(node, target_node)

          return false unless enter_scope(node, scopes, allow_singleton:)

          stack.concat(node.compact_child_nodes.reverse)
        end
        true
      end
      private_class_method :collect_scopes

      def self.enter_scope(node, scopes, allow_singleton:)
        if node.is_a?(Prism::SingletonClassNode)
          return false unless allow_singleton && node.expression.is_a?(Prism::SelfNode) && scopes.first

          scopes.unshift(SINGLETON_CLASS.bind_call(scopes.first))
        elsif node.is_a?(Prism::ModuleNode) || node.is_a?(Prism::ClassNode)
          path = static_path(node.constant_path)
          return false unless path

          resolved = new(scopes).resolve_path(path)
          return false unless resolved.is_a?(Module)

          scopes.unshift(resolved)
        end
        true
      end
      private_class_method :enter_scope

      def self.enclosing?(node, target)
        node.location.start_offset < target.location.start_offset &&
          node.location.end_offset >= target.location.end_offset
      end
      private_class_method :enclosing?

      def initialize(scopes)
        @scopes = scopes.dup.freeze
      end

      # Returns an Integer or plain UTF-8 String value, or nil if unsupported or unloaded.
      def resolve_value(node)
        path = self.class.static_path(node)
        return nil unless path

        value = resolve_path(path)
        return nil if value.equal?(UNRESOLVED)
        return value if INSTANCE_OF.bind_call(value, Integer)
        return value if plain_utf8_string?(value)

        nil
      end

      def resolve_path(path)
        parts = path.delete_prefix("::").split("::")
        rooted = path.start_with?("::")
        first = parts.shift
        value = rooted ? lookup(Object, first) : resolve_lexical(first)
        return UNRESOLVED if value.equal?(UNRESOLVED)

        resolve_nested(value, parts)
      end

      private

      def resolve_nested(value, parts)
        parts.reduce(value) do |parent, name|
          return UNRESOLVED unless parent.is_a?(Module)

          next_val = lookup(parent, name)
          return UNRESOLVED if next_val.equal?(UNRESOLVED)

          next_val
        end
      end

      def resolve_lexical(name)
        source = @scopes.find { |mod| defined_here?(mod, name) } ||
                 (@scopes.first && ancestor_with(@scopes.first, name)) ||
                 ancestor_with(Object, name)
        return UNRESOLVED unless source

        read_direct(source, name)
      end

      def lookup(owner, name)
        source = ancestor_with(owner, name)
        return UNRESOLVED unless source

        read_direct(source, name)
      end

      def defined_here?(owner, name)
        CONST_DEFINED.bind_call(owner, name, false)
      end

      def ancestor_with(owner, name)
        return owner if defined_here?(owner, name)

        ANCESTORS.bind_call(owner).find { |mod| defined_here?(mod, name) }
      end

      def read_direct(source, name)
        return UNRESOLVED if AUTOLOAD.bind_call(source, name, false)

        CONST_GET.bind_call(source, name, false)
      rescue TypeError, NameError
        UNRESOLVED
      end

      def plain_utf8_string?(value)
        INSTANCE_OF.bind_call(value, String) &&
          value.encoding == Encoding::UTF_8 &&
          value.valid_encoding? &&
          SINGLETON_METHODS.bind_call(value, true).empty?
      end
    end
  end
end
