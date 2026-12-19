# frozen_string_literal: true

module RSpecLean
  module Transformer
    # Translate a positional instance definition under the declared signature.
    class FunctionTransformer
      include Located

      def initialize(path)
        @path = path
      end

      def transform(node, spec)
        located(node) do
          reject_node(node) if node.receiver || node.name != spec.method_name
          params = parameters(node, spec)
          scope = params.to_h { |param| [param.name, param.type] }
          body = ExpressionTransformer.new(@path, scope).sequence(node.body, node)
          IR::Function.new(node.name, params, body, location(node))
        end
      end

      private

      def parameters(node, spec)
        args = node.parameters&.compact_child_nodes || []
        reject_node(node) unless args.all?(Prism::RequiredParameterNode) && args.map(&:name) == spec.parameters.keys
        typed_parameters(args, spec)
      end

      def typed_parameters(args, spec)
        args.map do |arg|
          reject_node(arg) unless spec.parameters.fetch(arg.name).equal?(Integer)
          IR::Parameter.new(arg.name, IR::INTEGER, location(arg))
        end
      end
    end
  end
end
