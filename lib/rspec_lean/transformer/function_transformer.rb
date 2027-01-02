# frozen_string_literal: true

module RSpecLean
  module Transformer
    # Translate a pure instance, class, or module method definition under the declared signature.
    class FunctionTransformer
      include Located

      def initialize(path)
        @path = path
      end

      def transform(node, spec, constants: nil)
        located(node) do
          reject_node(node) unless valid_definition?(node, spec)
          params = parameters(node, spec)
          scope = params.to_h { |param| [param.name, param.type] }
          body = ExpressionTransformer.new(@path, scope, constants:).sequence(node.body, node)
          IR::Function.new(node.name, params, body, location(node), spec.kind)
        end
      end

      private

      def valid_definition?(node, spec)
        return false unless node.name == spec.method_name
        return node.receiver.nil? if spec.instance?

        node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)
      end

      def parameters(node, spec)
        args = node.parameters&.compact_child_nodes || []
        unless args.all? { |arg| supported_parameter?(arg) } && args.map(&:name) == spec.parameters.keys
          reject_node(node)
        end
        typed_parameters(args, spec)
      end

      def supported_parameter?(arg)
        arg.is_a?(Prism::RequiredParameterNode) || arg.is_a?(Prism::RequiredKeywordParameterNode)
      end

      def typed_parameters(args, spec)
        args.map do |arg|
          type = IR.type_for(spec.parameters.fetch(arg.name))
          reject_node(arg) if type.is_a?(IR::Unsupported)
          kind = arg.is_a?(Prism::RequiredKeywordParameterNode) ? :keyword : :positional
          IR::Parameter.new(arg.name, type, location(arg), kind)
        end
      end
    end
  end
end
