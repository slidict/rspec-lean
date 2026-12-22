# frozen_string_literal: true

module RSpecLean
  module Dsl
    # Shared declaration checks for the two framework adapters.
    module Specification
      module_function

      def build(target:, method_name:, parameters:, body:, **context)
        validate_method(target, method_name, parameters.keys)
        validate_types(parameters)
        raise SpecificationError, "a proof block is required" unless body.is_a?(Proc)
        raise SpecificationError, "unknown proof syntax" unless %i[rspec minitest].include?(context[:syntax])

        check_signature("block", body.parameters, parameters.keys, %i[req opt])
        parameters = parameters.transform_values { |type| type.is_a?(Array) ? type.dup.freeze : type }
        RSpecLean::Specification.new(target:, method_name:, parameters:, body:, **context)
      end

      def validate_types(parameters)
        return if parameters.values.all? { |type| type?(type) }

        raise SpecificationError, "each parameter type must be a Class or a one-element Array of a Class"
      end

      # An element type in brackets, such as [Integer], declares an Array of it.
      def type?(type)
        type.is_a?(Class) || (type.is_a?(Array) && type.one? && type.first.is_a?(Class))
      end

      def validate_method(target, name, names)
        raise SpecificationError, "target must be a Class" unless target.is_a?(Class)
        raise SpecificationError, "method name must be a Symbol" unless name.is_a?(Symbol)
        raise SpecificationError, "#{name} must be a public instance method" unless target.public_method_defined?(name)

        check_signature("method", target.instance_method(name).parameters, names, [:req])
      end

      def check_signature(label, signature, names, kinds)
        return if signature.all? { |kind, _| kinds.include?(kind) } && signature.map(&:last) == names

        raise SpecificationError, "#{label} must match declared positional parameters #{names.inspect} in order"
      end
    end
  end
end
