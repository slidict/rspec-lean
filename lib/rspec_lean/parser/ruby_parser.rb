# frozen_string_literal: true

module RSpecLean
  module Parser
    # Index candidates by syntax and source position without loading the file.
    class RubyParser
      def initialize(text, path)
        require "prism"

        @path = path
        result = Prism.parse(text, filepath: path)
        error = result.errors.first
        raise SpecificationError, "#{path}:#{error.location.start_line}: syntax error: #{error.message}" if error

        @root = result.value
      end

      def parse(line, name)
        reject_dynamic_definition(line)
        unique(line, "instance def #{name}", skip: Prism::SingletonClassNode) do |node|
          node.is_a?(Prism::DefNode) && node.location.start_line == line && node.name == name && !node.receiver
        end
      end

      private

      def reject_dynamic_definition(line)
        nodes(nil).grep(Prism::CallNode).each do |call|
          next unless %i[define_method class_eval module_eval].include?(call.name)
          next unless call.location.start_line == line

          unsupported(call)
        end
      end

      def unique(line, label, skip: nil, &)
        matches = nodes(skip).select(&)
        return matches.first if matches.one?

        reason = matches.empty? ? "Missing" : "Ambiguous"
        raise SpecificationError, "#{@path}:#{line}: #{reason} #{label}"
      end

      def nodes(skip, skip_block: nil)
        Enumerator.new do |output|
          stack = [@root]
          until stack.empty?
            node = stack.pop
            next if skip && node.is_a?(skip)

            output << node
            block = skip_block&.call(node) ? node.block : nil
            stack.concat(node.compact_child_nodes.reject { |child| child.equal?(block) })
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
