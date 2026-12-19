# frozen_string_literal: true

module RSpecLean
  module Analyzer
    # Keep the declaration receiver and framework available during parsing.
    class DeclarationParser < Parser::SpecificationParser
      SYNTAX = { rspec: :prove, minitest: :assert_proof }.freeze

      def proof(spec)
        @spec = spec
        parse(spec.location.last, method_parameters: spec.parameters.keys, target_name: spec.target.name)
      end

      private

      def reject_custom_subject(call)
        super
        groups = nodes(nil).select { |node| enclosing_group?(node, call) }
        groups.reverse_each do |group|
          name = arguments(group).first
          next unless name.is_a?(Prism::ConstantReadNode) || name.is_a?(Prism::ConstantPathNode)

          unsupported(name) unless constant(name).delete_prefix("::") == @spec.target.name
          break
        end
      end

      def custom_subject(body)
        helpers = %i[let let! subject!]
        body.child_nodes.compact.each do |node|
          unsupported(node) if node.is_a?(Prism::CallNode) && helpers.include?(node.name)
        end
        super
      end

      def check_setup(node)
        node.body.child_nodes.compact.each do |child|
          unsupported(child) if child.respond_to?(:name) && child.name == :setup
        end
      end

      def reject_setup(call)
        nodes(nil).each do |node|
          next unless node.is_a?(Prism::ClassNode) && node.location.start_offset < call.location.start_offset
          next unless node.location.end_offset > call.location.end_offset

          check_setup(node)
        end
      end

      def check_target(call, target)
        reject_setup(call)
        unsupported(call) unless target.delete_prefix("::") == @spec.target.name
      end

      def declaration(call)
        name, types, target = super
        unsupported(call) unless SYNTAX[@spec.syntax] == call.name && name == @spec.method_name
        check_target(call, target) if target
        unsupported(call) unless types.values.all? { |type| type.delete_prefix("::") == "Integer" }
        [name, types, target]
      end
    end

    # Normalize the two assertion grammars after parser shape validation.
    module Claims
      private

      def claim(node)
        args = node.arguments.arguments
        return expectation(node, args.first) if @spec.syntax == :rspec

        assertion(node, args)
      end

      def assertion(node, args)
        case node.name
        when :assert then expression(args.first)
        when :assert_equal then equality(args.last, args.first, node)
        when :assert_operator then comparison(args[1].unescaped.to_sym, args.first, args.last, node)
        else reject_node(node)
        end
      end

      def expectation(node, matcher)
        reject_node(node) unless node.name == :to
        actual = node.receiver.arguments.arguments.first
        expected = matcher.arguments.arguments.first
        return equality(actual, expected, node) if matcher.name == :eq

        comparison(matcher.name, actual, expected, node)
      end

      def equality(actual, expected, node)
        return expression(actual) if expected.is_a?(Prism::TrueNode)

        comparison(:==, actual, expected, node)
      end

      def comparison(operator, left, right, node)
        IR::Binary.new(operator, expression(left), expression(right), location(node))
      end
    end

    # Branch-local values are substituted only within that branch.
    class ProofTransformer
      include Transformer::Located
      include Claims

      def initialize(spec, target)
        @spec = spec
        @target = target
        @path = spec.location.first
        @scope = target.parameters.to_h { |param| [param.name, param.type] }
        @bindings = []
        @obligations = []
      end

      def transform(body)
        statements(body, nil)
        located(body) do
          IR::Theorem.new(@target, @target.parameters, @bindings, @obligations, location(body))
        end
      end

      private

      def expression(node)
        Transformer::ExpressionTransformer.new(@path, @scope, target: @target, spec: @spec).transform(node)
      end

      def statements(body, guard)
        body&.body&.each do |node|
          located(node) do
            case node
            when Prism::IfNode then branch(node, guard)
            when Prism::LocalVariableWriteNode then bind(node, guard)
            else @obligations << IR::Obligation.new(claim(node), guard, location(node))
            end
          end
        end
      end

      def bind(node, guard)
        reject_node(node) if @scope.key?(node.name)
        value = expression(node.value)
        @bindings << IR::Binding.new(node.name, value, location(node)) unless guard
        @scope[node.name] = guard ? value : value.type
      end

      def branch(node, guard)
        condition = expression(node.predicate)
        negative = IR::Unary.new(:!, condition, location(node))
        outer = @scope
        @scope = outer.dup
        statements(node.statements, combine(guard, condition))
        @scope = outer.dup
        alternative(node, combine(guard, negative))
        @scope = outer
      end

      def alternative(node, guard)
        other = node.respond_to?(:subsequent) ? node.subsequent : node.consequent
        case other
        when Prism::IfNode then located(other) { branch(other, guard) }
        when Prism::ElseNode then statements(other.statements, guard)
        end
      end

      def combine(guard, condition)
        guard ? IR::Binary.new(:"&&", guard, condition, condition.location) : condition
      end
    end

    # Read source without invoking the method, instantiating the class or yielding.
    class Validator
      def validate(spec)
        path, line = spec.location
        target = function(spec)
        proof = declaration(spec, path)
        theorem = ProofTransformer.new(spec, target).transform(proof.body)
        TypeChecker.new.check(theorem, spec)
      rescue SpecificationError => e
        raise if e.message.match?(/:\d+:/)

        raise SpecificationError, "#{path}:#{line}: #{e.message}"
      end

      private

      def declaration(spec, path)
        document = Source::SourceReader.read(path)
        DeclarationParser.new(document.text, path).proof(spec)
      end

      def check_class(klass)
        raise SpecificationError, "expected a named class" unless klass.is_a?(Class) && klass.name
        return if klass.instance_method(:initialize).owner == BasicObject && klass.method(:new).owner == Class

        raise SpecificationError, "unsupported initialization"
      end

      def function(spec)
        check_class(spec.target)
        path, line = Source::MethodResolver.new.resolve(spec.target, spec.method_name)
        document = Source::SourceReader.read(path)
        node = Parser::RubyParser.new(document.text, path).parse(line, spec.method_name)
        Transformer::FunctionTransformer.new(path).transform(node, spec)
      end
    end
  end
end
