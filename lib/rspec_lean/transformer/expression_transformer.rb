# frozen_string_literal: true

require_relative "array_expressions"

module RSpecLean
  module Transformer
    # Attach the innermost source position to IR validation errors.
    module Located
      def location(node)
        loc = node.location
        IR::Location.new(@path, loc.start_line, loc.start_column)
      end

      def located(node)
        yield
      rescue SpecificationError => e
        raise if e.message.start_with?("#{@path}:")

        loc = location(node)
        raise SpecificationError, "#{@path}:#{loc.line}:#{loc.column + 1}: #{e.message}"
      end

      def reject_node(node)
        located(node) { raise SpecificationError, "unsupported #{node.type} #{node.location.slice}" }
      end
    end

    # Match stateless instance and singleton syntax without resolving constants.
    module Receivers
      private

      def target_receiver?(node)
        return false unless @target && node.name == @target.name

        @spec.singleton? ? singleton_receiver?(node.receiver) : instance?(node.receiver)
      end

      def plain_call?(node)
        !node.block && node.call_operator != "&."
      end

      def instance?(node)
        return false unless node.is_a?(Prism::CallNode)
        return false if node.arguments || !plain_call?(node)
        return @spec.syntax == :rspec && node.name == :subject unless node.receiver
        return false unless node.name == :new

        singleton_receiver?(node.receiver)
      end

      def singleton_receiver?(node)
        if node.is_a?(Prism::CallNode)
          @spec.syntax == :rspec && node.receiver.nil? && node.name == :described_class &&
            !node.arguments && plain_call?(node)
        else
          # DeclarationParser already resolved and checked this constant.
          node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
        end
      end
    end

    # Map call-site positional and keyword arguments into canonical IR parameter order.
    module TargetCalls
      private

      # Ruby evaluates `recv.m = v` and `recv[k] = v` to v, not to the method result.
      def assignment_call?(node)
        node.name.end_with?("=") && !%i[== != <= >= ===].include?(node.name)
      end

      def target_call(node, args)
        reject_node(node) if assignment_call?(node)
        values = ordered_call_arguments(node, args)
        reject_node(node) unless values.map(&:type) == @target.parameters.map(&:type)
        IR::Call.new(node.name, values, @target.body.type, location(node))
      end

      def ordered_call_arguments(node, args)
        positional_params, keyword_params = @target.parameters.partition(&:positional?)
        return args.map { |arg| transform(arg) } if keyword_params.empty?

        keyword_arguments(node, args, positional_params.size, keyword_params)
      end

      def keyword_arguments(node, args, positional_arity, keyword_params)
        keyword_hash = args.last
        reject_node(node) unless keyword_hash.is_a?(Prism::KeywordHashNode)
        positional = args[0...-1]
        reject_node(node) unless positional.size == positional_arity
        keywords = extract_keywords(keyword_hash)
        reject_node(node) unless matching_keywords?(keywords, keyword_params)
        positional.map { |arg| transform(arg) } + keyword_params.map { |param| keywords.fetch(param.name) }
      end

      def matching_keywords?(keywords, keyword_params)
        keywords.size == keyword_params.size && keyword_params.all? { |param| keywords.key?(param.name) }
      end

      def extract_keywords(hash)
        hash.elements.each_with_object({}) do |pair, map|
          key = keyword_name(pair, map)
          map[key] = transform(keyword_value(pair))
        end
      end

      def keyword_name(pair, map)
        reject_node(pair) unless pair.is_a?(Prism::AssocNode) && pair.key.is_a?(Prism::SymbolNode)
        key = pair.key.unescaped.to_sym
        reject_node(pair) if map.key?(key)
        key
      end

      def keyword_value(pair)
        pair.value.is_a?(Prism::ImplicitNode) ? pair.value.value : pair.value
      end
    end

    # Only proof expressions have access to a target function.
    class ExpressionTransformer
      include Located
      include Receivers
      include TargetCalls
      include ArrayExpressions

      BINARY = (IR::ARITHMETIC + IR::COMPARISONS).freeze

      def initialize(path, scope, target: nil, spec: nil)
        @path = path
        @scope = scope
        @target = target
        @spec = spec
        @block_depth = 0
      end

      def transform(node)
        located(node) { translate(node) }
      end

      def sequence(body, parent)
        reject_node(parent) unless body.is_a?(Prism::StatementsNode) && !body.body.empty?
        bindings = body.body[0...-1]
        result = body.body.last
        nested = dup
        nested.bind_sequence(bindings, result)
      end

      protected

      def single(body, node)
        reject_node(node) unless body.is_a?(Prism::StatementsNode) && body.body.one?
        transform(body.body.first)
      end

      def bind_sequence(bindings, result)
        return transform(result) if bindings.empty?

        assignment = bindings.first
        reject_node(assignment) unless assignment.is_a?(Prism::LocalVariableWriteNode)
        value = transform(assignment.value)
        @scope = @scope.merge(assignment.name => value.type)
        IR::Let.new(assignment.name, value, bind_sequence(bindings.drop(1), result), location(assignment))
      end

      private

      def translate(node)
        case node
        when Prism::IntegerNode then IR::Literal.new(node.value, location(node))
        when Prism::LocalVariableReadNode then variable(node)
        when Prism::ParenthesesNode then single(node.body, node)
        when Prism::IfNode then conditional(node)
        when Prism::AndNode, Prism::OrNode then logical(node)
        when Prism::CallNode, Prism::ArrayNode then compound(node)
        else reject_node(node)
        end
      end

      # A local of an enclosing block is one scope further out for each level.
      def variable(node)
        reject_node(node) if node.depth > @block_depth
        type = @scope.fetch(node.name) { raise SpecificationError, "unbound variable #{node.name}" }
        return type if type.is_a?(IR::Expression)

        IR::Variable.new(node.name, type, location(node))
      end

      def logical(node)
        op = node.operator.to_sym
        IR::Binary.new(op, transform(node.left), transform(node.right), location(node))
      end

      def conditional(node)
        branch = node.respond_to?(:subsequent) ? node.subsequent : node.consequent
        reject_node(node) unless branch
        alternative = branch.is_a?(Prism::IfNode) ? transform(branch) : single(branch.statements, branch)
        IR::Conditional.new(transform(node.predicate), single(node.statements, node), alternative, location(node))
      end

      def compound(node)
        node.is_a?(Prism::ArrayNode) ? array(node) : operation(node)
      end

      def operation(node)
        return iteration(node) if node.block

        reject_node(node) unless node.receiver && plain_call?(node)
        args = node.arguments&.arguments || []
        return target_call(node, args) if target_receiver?(node)

        primitive(node, args)
      end

      def primitive(node, args)
        op = ALIASES.fetch(node.name, node.name)
        left = transform(node.receiver)
        return IR::Unary.new(op, left, location(node)) if args.empty? && IR::UNARY.key?(op)
        return IR::Binary.new(op, left, transform(args.first), location(node)) if args.one? && BINARY.include?(op)

        array_send(node, op, left, args)
      end
    end
  end
end
