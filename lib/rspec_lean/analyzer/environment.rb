# frozen_string_literal: true

module RSpecLean
  module Analyzer
    # Index lexical scopes without loading constants or evaluating either file.
    module Environment
      CORE = %w[Integer Numeric Comparable].freeze
      MUTATORS = %i[class_eval module_eval class_exec module_exec define_method alias_method
                    remove_method undef_method include prepend send __send__ public_send].freeze

      def index_constants(names)
        @names = names
        @modules = []
        @nesting = {}
        visit(@root, [])
        nodes(nil).each { |node| check_environment(node) }
        names
      end

      private

      def visit(node, nesting)
        if namespace?(node)
          nesting = enter_namespace(node, nesting)
        elsif node.is_a?(Prism::ConstantWriteNode)
          @names << qualify(node.name.to_s, nesting.first)
        end
        @nesting[node] = nesting
        node.compact_child_nodes.each { |child| visit(child, nesting) }
      end

      def enter_namespace(node, nesting)
        name = qualify(node.constant_path.location.slice, nesting.first)
        @names << name
        @modules << name if node.is_a?(Prism::ModuleNode)
        [name, *nesting]
      end

      def namespace?(node)
        node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
      end

      def qualify(name, owner)
        return name.delete_prefix("::") if name.start_with?("::") || !owner

        "#{owner}::#{name}"
      end

      def resolve(name, node)
        return name.delete_prefix("::") if name.start_with?("::")

        head = name.split("::").first
        scopes = @nesting.fetch(node)
        owner = scopes.find { |scope| @names.include?(qualify(head, scope)) }
        # An unqualified receiver in a module may shadow a top-level class.
        owner ||= scopes.find { |scope| @modules.include?(scope) } unless CORE.include?(head) || name.include?("::")
        qualify(name, owner)
      end

      def check_environment(node)
        case node
        when Prism::ModuleNode, Prism::ClassNode
          unsupported(node) if CORE.include?(@nesting[node].first)
        when Prism::SingletonClassNode
          unsupported(node) if core?(node.expression)
        when Prism::CallNode
          unsupported(node) if unsafe_call?(node)
        end
      end

      def unsafe_call?(node)
        node.name == :using || (MUTATORS.include?(node.name) && core?(node.receiver))
      end

      def core?(node)
        return false unless node
        return core?(node.receiver) if node.is_a?(Prism::CallNode) && %i[send __send__ public_send].include?(node.name)

        CORE.include?(node.location.slice.delete_prefix("::"))
      end
    end

    class ImplementationParser < Parser::RubyParser
      include Environment
    end
  end
end
