# frozen_string_literal: true

module RSpecLean
  module Dsl
    # Evaluates a proof specification block into an immutable RSpecLean::Specification.
    class Specification
      def self.build(target, method_name, &block)
        raise SpecificationError, "target must be a Class" unless target.is_a?(Class)
        raise SpecificationError, "specification block is required" unless block

        builder = new(target, method_name)
        builder.instance_eval(&block)
        builder.build
      end

      def initialize(target, method_name)
        @target = target
        @method_name = method_name
        @parameters = nil
        @preconditions = []
        @postconditions = []
        @returns = nil
      end

      def forall(params = nil, **kw_params)
        raise SpecificationError, "forall may only be declared once" unless @parameters.nil?

        @parameters = normalize_parameters(params, kw_params)
      end

      def requires(&block)
        raise SpecificationError, "requires requires a block" unless block

        @preconditions << block
      end

      def ensures(&block)
        raise SpecificationError, "ensures requires a block" unless block

        @postconditions << block
      end

      def returns(&block)
        raise SpecificationError, "returns requires a block" unless block
        raise SpecificationError, "returns may only be declared once" unless @returns.nil?

        @returns = block
      end

      def build
        validate_clauses!
        validate_arities!

        RSpecLean::Specification.new(
          target: @target,
          method_name: @method_name,
          parameters: @parameters,
          preconditions: @preconditions,
          postconditions: @postconditions,
          returns: @returns
        )
      end

      private

      def normalize_parameters(params, kw_params)
        raise SpecificationError, "forall parameters must be a Hash" if params && !params.is_a?(Hash)

        merged = (params || {}).merge(kw_params)
        merged.each_with_object({}) do |(name, type), normalized|
          normalized[name.to_sym] = type
        end
      end

      def validate_clauses!
        raise SpecificationError, "forall declaration is required" if @parameters.nil?
        return if @returns || !@postconditions.empty?

        raise SpecificationError, "specification must declare returns or ensures"
      end

      def validate_arities!
        param_count = @parameters.size
        @preconditions.each { |clause| check_exact_arity!(clause, param_count, "requires") }
        check_exact_arity!(@returns, param_count, "returns") if @returns
        @postconditions.each { |clause| check_ensures_arity!(clause, param_count) }
      end

      def check_exact_arity!(clause, expected, name)
        arity = clause.arity
        valid = arity >= 0 ? arity == expected : (-arity - 1) <= expected
        return if valid

        raise SpecificationError, "#{name} block arity (#{arity}) does not match #{expected} parameters"
      end

      def check_ensures_arity!(clause, param_count)
        arity = clause.arity
        max_args = param_count + 1
        valid = arity >= 0 ? (1..max_args).cover?(arity) : (-arity - 1) <= max_args
        return if valid

        raise SpecificationError,
              "ensures block arity (#{arity}) must accept result and up to #{param_count} parameters"
      end
    end
  end
end
