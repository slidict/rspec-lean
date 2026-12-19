# frozen_string_literal: true

module RSpecLean
  module Analyzer
    # Refinements can override dispatch without changing the core method table.
    module Environment
      def check_environment
        nodes(nil).each do |node|
          unsupported(node) if node.is_a?(Prism::CallNode) && node.name == :using
        end
      end
    end

    class ImplementationParser < Parser::RubyParser
      include Environment
    end
  end
end
