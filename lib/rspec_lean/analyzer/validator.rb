# frozen_string_literal: true

require_relative "environment"

module RSpecLean
  module Analyzer
    # Keep the declaration receiver and framework available during parsing.
    class DeclarationParser < Parser::SpecificationParser
      include Environment

      SYNTAX = { rspec: :prove, minitest: :assert_proof }.freeze

      HELPERS = %i[subject described_class].freeze
      HOOKS = %i[setup teardown before after around prepend_before append_before prepend_after append_after
                 allow allow_any_instance_of receive receive_messages stub stub_chain subject!].freeze
      DEFINERS = %i[let let! define_method define_singleton_method alias_method attr_reader attr_accessor].freeze

      def proof(spec, names)
        index_constants(names)
        nodes(nil).each { |node| reject_setup(node) }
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

      def constant(node)
        resolve(super, node)
      end

      def reject_setup(node)
        case node
        when Prism::DefNode
          unsupported(node) if (HELPERS + HOOKS).include?(node.name)
        when Prism::AliasMethodNode
          unsupported(node) if helper?(node.new_name)
        when Prism::CallNode
          unsupported(node) if override?(node)
        end
      end

      def helper?(arg)
        arg.respond_to?(:unescaped) && HELPERS.include?(arg.unescaped.to_sym)
      end

      def override?(node)
        return true if HOOKS.include?(node.name)
        return node.block || node.arguments if HELPERS.include?(node.name)

        DEFINERS.include?(node.name) && arguments(node).any? { |arg| helper?(arg) }
      end

      def declaration(call)
        name, types, target = super
        unsupported(call) unless SYNTAX[@spec.syntax] == call.name && name == @spec.method_name
        unsupported(call) if target && target != @spec.target.name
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

    # Keep existing bindings immutable so later assignments cannot change earlier claims.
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
        value = expression(node.value)
        return @scope[node.name] = value if guard || @scope.key?(node.name)

        @bindings << IR::Binding.new(node.name, value, location(node))
        @scope[node.name] = value.type
      end

      def branch(node, guard)
        condition = expression(node.predicate)
        negative = IR::Unary.new(:!, condition, location(node))
        outer = @scope
        @scope = outer.dup
        statements(node.statements, combine(guard, condition))
        positive = @scope
        @scope = outer.dup
        alternative(node, combine(guard, negative))
        merge_paths(positive, condition, location(node))
      end

      def merge_paths(positive, condition, loc)
        @scope.select! { |name, _| positive.key?(name) }
        @scope.each do |name, negative|
          value = positive.fetch(name)
          next if value.equal?(negative)

          yes = reference(name, value, loc)
          no = reference(name, negative, loc)
          @scope[name] = IR::Conditional.new(condition, yes, no, loc)
        end
      end

      def reference(name, value, loc)
        value.is_a?(IR::Expression) ? value : IR::Variable.new(name, value, loc)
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
        check_class(spec.target)
        target, names = function(spec)
        proof = declaration(spec, path, names)
        theorem = ProofTransformer.new(spec, target).transform(proof.body)
        TypeChecker.new.check(theorem, spec)
      rescue SpecificationError => e
        raise if e.message.match?(/:\d+:/)

        raise SpecificationError, "#{path}:#{line}: #{e.message}"
      end

      private

      def declaration(spec, path, names)
        document = Source::SourceReader.read(path)
        DeclarationParser.new(document.text, path).proof(spec, names)
      end

      def check_class(klass)
        raise SpecificationError, "expected a named class" unless klass.is_a?(Class) && klass.name
        return if klass.instance_method(:initialize).owner == BasicObject && klass.method(:new).owner == Class

        raise SpecificationError, "unsupported initialization"
      end

      def function(spec)
        path, line = Source::MethodResolver.new.resolve(spec.target, spec.method_name)
        document = Source::SourceReader.read(path)
        parser = ImplementationParser.new(document.text, path)
        names = parser.index_constants([*Environment::CORE, spec.target.name])
        node = parser.parse(line, spec.method_name)
        [Transformer::FunctionTransformer.new(path).transform(node, spec), names]
      end
    end
  end
end
