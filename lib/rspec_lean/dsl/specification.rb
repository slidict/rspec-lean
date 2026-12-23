# frozen_string_literal: true

module RSpecLean
  module Dsl
    # Shared declaration checks for the two framework adapters.
    module Specification
      module_function

      # Explicit keywords, so that an unknown one (such as kind:) is an error instead of being ignored.
      def build(target:, method_name:, parameters:, body:, location:, syntax: nil) # rubocop:disable Metrics/ParameterLists
        name, kind = parse_selector(method_name)
        validate_method(target, name, parameters.keys, kind)
        validate_types(parameters)
        raise SpecificationError, "a proof block is required" unless body.is_a?(Proc)
        raise SpecificationError, "unknown proof syntax" unless %i[rspec minitest].include?(syntax)

        check_signature("block", body.parameters, parameters.keys, %i[req opt])
        RSpecLean::Specification.new(target:, method_name: name, parameters:, body:, kind:, syntax:, location:)
      end

      def validate_types(parameters)
        return if parameters.values.all? { |type| type?(type) }

        raise SpecificationError, "each parameter type must be a Class or a one-element Array of a Class"
      end

      # An element type in brackets, such as [Integer], declares an Array of it.
      def type?(type)
        type.is_a?(Class) || (type.is_a?(Array) && type.size == 1 && type.first.is_a?(Class))
      end

      # The selector alone decides the method kind: :m is an instance method, ".m" a singleton method.
      def parse_selector(selector)
        case selector
        when Symbol then symbol_selector(selector)
        when String then string_selector(selector)
        else raise SpecificationError, "method name must be a Symbol or a '.method' String"
        end
      end

      def symbol_selector(selector)
        raise SpecificationError, "method name must not be empty" if selector.empty? || selector.start_with?(".")

        [selector, :instance]
      end

      def string_selector(selector)
        unless selector.start_with?(".") && selector.bytesize > 1 && !selector.match?(/\s/)
          raise SpecificationError, "method name must be a Symbol or a '.method' String"
        end

        [selector.delete_prefix(".").to_sym, :singleton]
      end

      def validate_method(target, name, names, kind)
        method = lookup_method(target, name, kind)
        check_signature("method", method.parameters, names, %i[req keyreq])
      end

      def lookup_method(target, name, kind)
        owner = kind == :singleton ? singleton_owner(target, name) : instance_owner(target, name)
        Module.instance_method(:public_instance_method).bind_call(owner, name)
      end

      def singleton_owner(target, name)
        raise SpecificationError, "target must be a Class or Module" unless target.is_a?(Module)

        owner = Object.instance_method(:singleton_class).bind_call(target)
        return owner if Module.instance_method(:public_method_defined?).bind_call(owner, name)

        raise SpecificationError, ".#{name} must be a public class or module method"
      end

      def instance_owner(target, name)
        raise SpecificationError, "target must be a Class" unless target.is_a?(Class)
        return target if Module.instance_method(:public_method_defined?).bind_call(target, name)

        raise SpecificationError, "#{name} must be a public instance method"
      end

      def check_signature(label, signature, names, kinds)
        valid = signature.all? { |param| param.size == 2 && kinds.include?(param.first) }
        return if valid && signature.map(&:last) == names

        raise SpecificationError, "#{label} must match declared parameters #{names.inspect} in order"
      end
    end
  end
end
