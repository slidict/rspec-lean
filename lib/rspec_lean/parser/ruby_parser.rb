# frozen_string_literal: true

module RSpecLean
  module Parser
    # Match `def self.m`, `class << self`, and `module_function` definitions.
    module SingletonDefinitions
      VISIBILITY_CALLS = %i[module_function public private protected].freeze

      private

      def unique_singleton(line, name)
        matches = singleton_matches(line, name)
        return matches.first if matches.one?

        reason = matches.empty? ? "Missing" : "Ambiguous"
        raise SpecificationError, "#{@path}:#{line}: #{reason} singleton def #{name}"
      end

      def singleton_matches(line, name)
        matches = []
        each_scoped_node do |node, scopes, inline_mf|
          next unless matching_def?(node, line, name) && singleton_definition?(node, scopes, inline_mf)

          matches << node
        end
        matches
      end

      def each_scoped_node
        stack = [[@root, [], false]]
        until stack.empty?
          node, scopes, inline_mf = stack.pop
          yield node, scopes, inline_mf
          next_scopes = scope_node?(node) ? [*scopes, node] : scopes
          push_children(stack, node, next_scopes)
        end
      end

      def push_children(stack, node, scopes)
        if (inline_def = inline_module_function_def(node))
          stack << [inline_def, scopes, true]
          return
        end

        node.compact_child_nodes.each { |child| stack << [child, scopes, false] }
      end

      def inline_module_function_def(node)
        return nil unless module_function_call?(node)

        args = node.arguments&.arguments || []
        args.one? && args.first.is_a?(Prism::DefNode) ? args.first : nil
      end

      def scope_node?(node)
        node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode) || node.is_a?(Prism::SingletonClassNode)
      end

      def singleton_definition?(node, scopes, inline_mf)
        return !scopes.last.is_a?(Prism::SingletonClassNode) if node.receiver.is_a?(Prism::SelfNode)
        return false if node.receiver

        singleton_self_scope?(scopes) || module_function_def?(node, scopes, inline_mf)
      end

      def singleton_self_scope?(scopes)
        scopes.last.is_a?(Prism::SingletonClassNode) &&
          scopes.last.expression.is_a?(Prism::SelfNode) &&
          scopes.one?(Prism::SingletonClassNode)
      end

      def module_function_def?(node, scopes, inline_mf)
        return scopes.empty? || scopes.last.is_a?(Prism::ModuleNode) if inline_mf
        return false unless scopes.last.is_a?(Prism::ModuleNode)

        module_function_in_body?(node, scopes.last.body)
      end

      def module_function_in_body?(def_node, body)
        return false unless body.is_a?(Prism::StatementsNode)

        statements = body.body
        index = statements.index { |stmt| stmt.equal?(def_node) }
        return false unless index

        bare_module_function?(statements.take(index)) ||
          named_module_function?(statements.drop(index + 1), def_node.name)
      end

      def bare_module_function?(statements)
        active = false
        statements.each do |stmt|
          active = stmt.name == :module_function if bare_visibility_call?(stmt)
        end
        active
      end

      def bare_visibility_call?(node)
        bare_call?(node) && !node.arguments && VISIBILITY_CALLS.include?(node.name)
      end

      def named_module_function?(statements, name)
        statements.any? do |stmt|
          module_function_call?(stmt) &&
            (stmt.arguments&.arguments || []).any? { |arg| named_method_arg?(arg, name) }
        end
      end

      def module_function_call?(node)
        bare_call?(node) && node.name == :module_function
      end

      def bare_call?(node)
        node.is_a?(Prism::CallNode) && !node.receiver && !node.block
      end

      def named_method_arg?(arg, name)
        (arg.is_a?(Prism::SymbolNode) || arg.is_a?(Prism::StringNode)) && arg.unescaped.to_sym == name
      end
    end

    # Index candidates by syntax and source position without loading the file.
    class RubyParser
      include SingletonDefinitions

      DYNAMIC_DEFINERS = %i[define_method define_singleton_method class_eval module_eval instance_eval].freeze

      def initialize(text, path)
        require "prism"

        @path = path
        result = Prism.parse(text, filepath: path)
        error = result.errors.first
        raise SpecificationError, "#{path}:#{error.location.start_line}: syntax error: #{error.message}" if error

        @root = result.value
      end

      def parse(line, name, kind: :instance)
        definition = unique_definition(line, name, kind)
        reject_dynamic_definitions(definition)
        definition
      end

      private

      def unique_definition(line, name, kind)
        return unique_instance(line, name) if kind == :instance
        return unique_singleton(line, name) if kind == :singleton

        raise SpecificationError, "#{@path}:#{line}: unknown method kind #{kind.inspect}"
      end

      def unique_instance(line, name)
        unique(line, "instance def #{name}", skip: Prism::SingletonClassNode) do |node|
          matching_def?(node, line, name) && !node.receiver
        end
      end

      # A dynamic definition anywhere in the enclosing class or module could replace the target,
      # so reject it wherever it appears there. A top-level target has the whole file as its scope.
      def reject_dynamic_definitions(definition)
        nodes(nil, from: enclosing_body(definition)).grep(Prism::CallNode).each do |call|
          unsupported(call) if DYNAMIC_DEFINERS.include?(call.name)
        end
      end

      def enclosing_body(definition)
        offset = definition.location.start_offset
        bodies = nodes(nil).select do |node|
          (node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)) &&
            node.location.start_offset <= offset && offset < node.location.end_offset
        end
        bodies.max_by { |node| node.location.start_offset } || @root
      end

      def matching_def?(node, line, name)
        node.is_a?(Prism::DefNode) && node.location.start_line == line && node.name == name
      end

      def unique(line, label, skip: nil, &)
        matches = nodes(skip).select(&)
        return matches.first if matches.one?

        reason = matches.empty? ? "Missing" : "Ambiguous"
        raise SpecificationError, "#{@path}:#{line}: #{reason} #{label}"
      end

      def nodes(skip, from: @root)
        Enumerator.new do |output|
          stack = [from]
          until stack.empty?
            node = stack.pop
            next if skip && node.is_a?(skip)

            output << node
            stack.concat(node.compact_child_nodes)
          end
        end
      end

      def unsupported(node)
        loc = node.location
        raise SpecificationError,
              "#{@path}:#{loc.start_line}:#{loc.start_column + 1}: unsupported #{node.type} #{loc.slice}"
      end
    end
  end
end
