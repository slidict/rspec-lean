# frozen_string_literal: true

require "objspace"

module RSpecLean
  module Analyzer
    # Resolves already-loaded Integer and plain UTF-8 String constants in a fixed
    # lexical nesting without triggering autoload or const_missing.
    class ConstantResolver
      CONST_DEFINED = Module.instance_method(:const_defined?)
      CONSTANTS = Module.instance_method(:constants)
      CONST_GET = Module.instance_method(:const_get)
      AUTOLOAD = Module.instance_method(:autoload?)
      ANCESTORS = Module.instance_method(:ancestors)
      SINGLETON_METHODS = Object.instance_method(:singleton_methods)
      PRIVATE_METHODS = Module.instance_method(:private_instance_methods)
      PUBLIC_METHODS = Kernel.instance_method(:public_methods)
      STRING_OPERATIONS = %i[+ == != ! to_s encoding valid_encoding? is_a? nil?].freeze
      SAME = BasicObject.instance_method(:equal?)
      IS_A = Kernel.instance_method(:is_a?)
      INSTANCE_OF = Kernel.instance_method(:instance_of?)
      SINGLETON_CLASS = Kernel.instance_method(:singleton_class)
      UNRESOLVED = Object.new.freeze

      def self.for_node(root, target_node, owner:, allow_singleton: false)
        scopes = []
        return unless collect_scopes(root, target_node, scopes, allow_singleton:)

        # Reloading can leave a method on the old class while the source
        # path now names a different class with different constants.
        return if scopes.any? && !SAME.bind_call(owner, scopes.first) &&
                  !SAME.bind_call(SINGLETON_CLASS.bind_call(owner), scopes.first)

        new(scopes)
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
          return false unless IS_A.bind_call(resolved, Module)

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
        return nil if UNRESOLVED.equal?(value)
        return value if INSTANCE_OF.bind_call(value, Integer)
        return value if plain_utf8_string?(value)

        nil
      end

      def target?(node, target)
        path = self.class.static_path(node)
        path && SAME.bind_call(target, resolve_path(path))
      end

      def resolve_path(path)
        parts = path.delete_prefix("::").split("::")
        rooted = path.start_with?("::")
        first = parts.shift
        value = rooted ? lookup(Object, first) : resolve_lexical(first)
        return UNRESOLVED if UNRESOLVED.equal?(value)

        resolve_nested(value, parts)
      end

      private

      def resolve_nested(value, parts)
        parts.reduce(value) do |parent, name|
          return UNRESOLVED unless IS_A.bind_call(parent, Module)

          next_val = lookup(parent, name)
          return UNRESOLVED if UNRESOLVED.equal?(next_val)

          next_val
        end
      end

      def resolve_lexical(name)
        source = @scopes.find { |mod| defined_here?(mod, name) } ||
                 (@scopes.first && ancestor_with(@scopes.first, name)) ||
                 (!IS_A.bind_call(@scopes.first, Class) && ancestor_with(Object, name))
        return UNRESOLVED unless source

        read_direct(source, name)
      end

      def lookup(owner, name)
        # Qualified references cannot see private constants or inherit
        # top-level constants from Object through a subclass.
        source = ancestor_with(owner, name, qualified: true)
        return UNRESOLVED unless source && CONSTANTS.bind_call(source, false).include?(name.to_sym)

        read_direct(source, name)
      end

      def defined_here?(owner, name)
        CONST_DEFINED.bind_call(owner, name, false)
      end

      def ancestor_with(owner, name, qualified: false)
        return owner if defined_here?(owner, name)

        ANCESTORS.bind_call(owner).find do |mod|
          next if qualified && SAME.bind_call(Object, mod)

          defined_here?(mod, name)
        end
      end

      def read_direct(source, name)
        return UNRESOLVED if AUTOLOAD.bind_call(source, name, false)

        CONST_GET.bind_call(source, name, false)
      rescue TypeError, NameError
        UNRESOLVED
      end

      def plain_utf8_string?(value)
        return false unless INSTANCE_OF.bind_call(value, String)
        return false unless standard_dispatch?(value)

        value.encoding == Encoding::UTF_8 && value.valid_encoding?
      end

      # Inspect an existing singleton class without creating one on the
      # caller's String. singleton_methods alone misses private overrides.
      def standard_dispatch?(value)
        klass = ObjectSpace.internal_class_of(value)
        return true if SAME.bind_call(klass, String)
        return false unless SINGLETON_METHODS.bind_call(value, true).empty?
        return false unless (STRING_OPERATIONS - PUBLIC_METHODS.bind_call(value, true)).empty?

        extensions = ANCESTORS.bind_call(klass).take_while { |mod| !SAME.bind_call(mod, String) }
        extensions.all? { |mod| PRIVATE_METHODS.bind_call(mod, false).empty? }
      end
    end
  end
end
