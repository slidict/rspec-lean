# frozen_string_literal: true

require_relative "environment"
require_relative "core_methods"

module RSpecLean
  module Analyzer
    # Keep the declaration receiver and framework available during parsing.
    class DeclarationParser < Parser::SpecificationParser
      include Environment

      SYNTAX = { rspec: :prove, minitest: :assert_proof }.freeze

      HOOKS = %i[setup teardown before_setup after_setup before_teardown after_teardown
                 before after around prepend_before append_before prepend_after append_after
                 allow allow_any_instance_of receive receive_messages stub stub_chain].freeze
      DEFINERS = %i[define_method define_singleton_method alias_method attr_reader attr_accessor].freeze

      def proof(spec, target = nil)
        check_environment
        @spec = spec
        keywords = target ? target.parameters.select(&:keyword?).map(&:name) : []
        target_name = Module.instance_method(:name).bind_call(spec.target)
        parse(spec.location.last, method_parameters: spec.parameters.keys, target_name:, kind: spec.kind,
                                  keyword_parameters: keywords)
      end

      def constant_resolver
        ConstantResolver.new(lexical_scopes)
      end

      private

      def validate_body(block, name, target, parameters, **)
        check_setup(@root)
        super
      end

      def reject_custom_subject(call)
        super
        groups = nodes(nil).grep(Prism::CallNode).select do |node|
          GROUPS.include?(node.name) && wraps_proof?(node, call)
        end
        groups.reverse_each do |group|
          name = arguments(group).first
          next unless name.is_a?(Prism::ConstantReadNode) || name.is_a?(Prism::ConstantPathNode)

          unsupported(name) unless matches_target?(name)
          break
        end
      end

      def matches_target?(node)
        constant(node)
        BasicObject.instance_method(:equal?).bind_call(resolve_path(constant_name(node)), @spec.target)
      end

      def check_setup(node)
        return if node.equal?(@proof_call) || unrelated?(node)

        check_definition(node)
        setup_children(node).each { |child| check_setup(child) }
      end

      def setup_children(node)
        children = node.compact_child_nodes
        if !rspec? && node.is_a?(Prism::CallNode) && !node.receiver && node.name == :assert_proof &&
           node.block.is_a?(Prism::BlockNode) && !wraps_proof?(node, @proof_call)
          children.delete(node.block)
        end
        children
      end

      def check_definition(node)
        case node
        when Prism::DefNode then unsupported(node) if HOOKS.include?(node.name)
        when Prism::AliasMethodNode then reject_hook(node.new_name)
        when Prism::CallNode then check_setup_call(node)
        when Prism::ClassNode then check_parent(node.superclass) unless rspec?
        end
      end

      def unrelated?(node)
        return false if enclosing?(node, @proof_call)

        case node
        when Prism::ClassNode, Prism::ModuleNode then true
        when Prism::DefNode then minitest_test?(node)
        when Prism::CallNode
          node.block &&
            (example_block?(node) || (GROUPS + %i[shared_context shared_examples let let!]).include?(node.name))
        else false
        end
      end

      def minitest_test?(node)
        !rspec? && !node.receiver && node.name.start_with?("test_")
      end

      def check_parent(parent)
        return unless parent

        constant(parent)
        base = resolve_path(constant_name(parent))
        return if BasicObject.instance_method(:equal?).bind_call(base, resolve_path("::Minitest::Test"))

        unsupported(parent)
      end

      def check_setup_call(node)
        unsupported(node) if HOOKS.include?(node.name)
        unsupported(node) if %i[include include_context include_examples it_behaves_like prepend].include?(node.name)
        return unless DEFINERS.include?(node.name)

        args = arguments(node)
        args = args.take(1) unless %i[attr_reader attr_accessor].include?(node.name)
        args.each { |arg| reject_hook(arg) }
      end

      def reject_hook(arg)
        unsupported(arg) unless arg.is_a?(Prism::SymbolNode) || arg.is_a?(Prism::StringNode)
        unsupported(arg) if HOOKS.include?(arg.unescaped.to_sym)
      end

      def declaration(call)
        name, types, target, kind = super
        unsupported(call) unless matching_declaration?(call, name, target, kind)
        unsupported(call) unless types.all? { |key, type| matches_type?(type, @spec.parameters[key]) }
        [name, types, target, kind]
      end

      def matching_declaration?(call, name, target, kind)
        SYNTAX[@spec.syntax] == call.name && name == @spec.method_name && kind == @spec.kind &&
          (!target || matches_target?(target))
      end

      # Integer, String or RSpecLean::Boolean, or [Integer] for an Array of Integers.
      def matches_type?(reference, declared)
        array = reference.is_a?(Array)
        return false unless array == declared.is_a?(Array)

        element = resolve_path(array ? reference.first : reference)
        same = BasicObject.instance_method(:equal?)
        return same.bind_call(element, Integer) if array

        IR::INPUTS.key?(element) && same.bind_call(element, declared)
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
        when :assert_nil then nil_claim(args.first, node)
        when :assert_equal then assert_equal_claim(args.first, args.last, node)
        when :assert_operator then comparison(args[1].unescaped.to_sym, args.first, args.last, node)
        else reject_node(node)
        end
      end

      # Minitest 6 fails assert_equal whenever the expected value is nil, and
      # Minitest 5 deprecates it. An expected value that may be nil is therefore
      # unsupported; assert_nil states that claim.
      def assert_equal_claim(expected, actual, node)
        type = expression(expected).type
        reject_node(node) if type == IR::NIL_TYPE || IR::OPTIONAL.value?(type)

        equality(actual, expected, node)
      end

      def expectation(node, matcher)
        reject_node(node) unless node.name == :to
        actual = node.receiver.arguments.arguments.first
        return nil_claim(actual, node) if matcher.name == :be_nil

        expected = matcher.arguments.arguments.first
        return equality(actual, expected, node) if %i[eq be].include?(matcher.name)

        comparison(matcher.name, actual, expected, node)
      end

      def nil_claim(actual, node)
        IR::Binary.new(:==, expression(actual), IR::Literal.new(nil, location(node)), location(node))
      end

      def equality(actual, expected, node)
        value = expression(actual)
        return value if expected.is_a?(Prism::TrueNode) && value.type == IR::BOOLEAN

        IR::Binary.new(:==, value, expression(expected), location(node))
      end

      def comparison(operator, left, right, node)
        IR::Binary.new(operator, expression(left), expression(right), location(node))
      end
    end

    # Keep existing bindings immutable so later assignments cannot change earlier claims.
    class ProofTransformer
      include Transformer::Located
      include Claims

      def initialize(spec, target, constants: nil)
        @spec = spec
        @target = target
        @constants = constants
        @path = spec.location.first
        @scope = target.parameters.to_h { |param| [param.name, param.type] }
        @used = @scope.dup
        @steps = { binding: [], claim: [], condition: [] }
        @order = []
      end

      def transform(body)
        statements(body, nil)
        located(body) do
          IR::Theorem.new(@target, @target.parameters, @steps[:binding], @steps[:claim],
                          location(body), @steps[:condition], @order)
        end
      end

      private

      def expression(node)
        Transformer::ExpressionTransformer.new(@path, @scope, target: @target, spec: @spec,
                                                              constants: @constants).transform(node)
      end

      def statements(body, guard)
        body&.body&.each do |node|
          located(node) do
            case node
            when Prism::IfNode then branch(node, guard)
            when Prism::LocalVariableWriteNode then bind(node.name, expression(node.value), location(node), guard)
            else record(:claim, IR::Obligation.new(claim(node), guard, location(node)))
            end
          end
        end
      end

      def record(kind, step)
        @order << kind
        @steps.fetch(kind) << step
        step
      end

      def bind(name, value, loc, guard = nil)
        key = name
        index = @steps[:binding].size
        while @used.key?(key)
          key = :"binding_#{index}"
          index += 1
        end
        @used[key] = true
        record(:binding, IR::Binding.new(key, value, loc, guard))
        @scope[name] = IR::Variable.new(key, value.type, loc)
      end

      def branch(node, guard)
        condition = expression(node.predicate)
        negative = IR::Unary.new(:!, condition, location(node))
        positive_guard = record(:condition, combine(guard, condition))
        outer = @scope
        @scope = outer.dup
        statements(node.statements, positive_guard)
        positive = @scope
        @scope = outer.dup
        alternative(node, combine(guard, negative))
        merge_paths(positive, condition, location(node), guard)
      end

      def merge_paths(positive, condition, loc, guard = nil)
        @scope.select! { |name, _| positive.key?(name) }
        @scope.each do |name, negative|
          value = positive.fetch(name)
          next if value.equal?(negative)

          yes = reference(name, value, loc)
          no = reference(name, negative, loc)
          bind(name, IR::Conditional.new(condition, yes, no, loc), loc, guard)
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
        check_environment(spec)
        target = function(spec)
        proof, constants = declaration(spec, path, target)
        theorem = ProofTransformer.new(spec, target, constants:).transform(proof.body)
        TypeChecker.new.check(theorem, spec)
      rescue SpecificationError => e
        raise if e.message.match?(/:\d+:/)

        raise SpecificationError, "#{path}:#{line}: #{e.message}"
      end

      private

      def declaration(spec, path, target)
        document = Source::SourceReader.read(path)
        parser = DeclarationParser.new(document.text, path)
        [parser.proof(spec, target), parser.constant_resolver]
      end

      def check_environment(spec)
        raise SpecificationError, "unsupported core method replacement" unless CoreMethods.intact?

        spec.singleton? ? check_singleton_target(spec.target) : check_instance_target(spec.target)
      end

      def check_instance_target(klass)
        raise SpecificationError, "expected a named class" unless klass.is_a?(Class) && target_name(klass)
        return if klass.instance_method(:initialize).owner == BasicObject && klass.method(:new).owner == Class

        raise SpecificationError, "unsupported initialization"
      end

      def check_singleton_target(target)
        return if target.is_a?(Module) && target_name(target)

        raise SpecificationError, "expected a named class or module"
      end

      def target_name(target)
        Module.instance_method(:name).bind_call(target)
      end

      def function(spec)
        path, line = Source::MethodResolver.new.resolve(spec.target, spec.method_name, kind: spec.kind)
        document = Source::SourceReader.read(path)
        parser = ImplementationParser.new(document.text, path)
        parser.check_environment
        node = parser.parse(line, spec.method_name, kind: spec.kind)
        constants = parser.constant_resolver(node, spec)
        Transformer::FunctionTransformer.new(path).transform(node, spec, constants:)
      end
    end
  end
end
