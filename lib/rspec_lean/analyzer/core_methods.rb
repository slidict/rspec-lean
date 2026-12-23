# frozen_string_literal: true

module RSpecLean
  module Analyzer
    # Check dispatch on every verification, including patches loaded from other files.
    module CoreMethods
      INTEGER = %i[+ - * -@ abs to_s < <= > >= == <=>].freeze
      COMMON = %i[! != == equal?].freeze
      COMPARABLE = %i[< <= > >= ==].freeze

      module_function

      def intact?
        builtins?(Array, Array, %i[all? join]) && numeric_intact? && values_intact? &&
          [BasicObject, Object, TrueClass, FalseClass, NilClass].all? { |type| builtins?(type, BasicObject, COMMON) } &&
          kernel_intact?
      rescue NameError
        false
      end

      def numeric_intact?
        builtins?(Integer, Integer, INTEGER) && builtins?(Integer, BasicObject, %i[! != equal?]) &&
          builtins?(Comparable, Comparable, COMPARABLE)
      end

      def values_intact?
        builtins?(String, String, %i[+ == to_s codepoints encoding valid_encoding?]) &&
          builtins?(String, BasicObject, %i[! != equal?]) &&
          builtins?(NilClass, NilClass, %i[nil?]) &&
          [Integer, String, TrueClass, FalseClass].all? { |type| builtins?(type, Kernel, %i[nil?]) }
      end

      def kernel_intact?
        COMMON.none? { |name| Kernel.method_defined?(name) || Kernel.private_method_defined?(name) }
      end

      def builtins?(type, owner, names)
        # This also checks Array#all? itself before using it in the other checks.
        names.each do |name|
          method = Module.instance_method(:public_instance_method).bind_call(type, name)
          return false unless method.owner.equal?(owner) && method.original_name == name && native?(method)
        end
        true
      end

      # MRI also exposes certain numeric primitives as VM delegates to C.
      def native?(method)
        return true if method.source_location.nil?
        return false unless %i[abs -@].include?(method.name)
        unless defined?(RubyVM::InstructionSequence) && method.source_location.first == "<internal:numeric>"
          return false
        end

        code = RubyVM::InstructionSequence.of(method)
        code && code.to_a.last.grep(Array).map(&:first) == %i[opt_invokebuiltin_delegate_leave leave]
      end
    end
  end
end
