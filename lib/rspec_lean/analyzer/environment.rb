# frozen_string_literal: true

require_relative "constant_resolver"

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

    # Anchor constant lookup to the owner of the loaded method.
    class ImplementationParser < Parser::RubyParser
      include Environment

      def constant_resolver(node, spec)
        ConstantResolver.for_node(@root, node, owner: spec.target, allow_singleton: spec.singleton?)
      end
    end
  end
end
