# frozen_string_literal: true

module RSpecLean
  module Analyzer
    # Check dispatch on every verification, including patches loaded from other files.
    module CoreMethods
      INTEGER = %i[+ - * -@ abs < <= > >= == <=>].freeze
      COMMON = %i[! != ==].freeze
      COMPARABLE = %i[< <= > >= ==].freeze
      ARRAY = %i[length size sum empty? reverse + include? fetch map select filter reject count any? all? ==].freeze
      # The checks below iterate with this captured Array#all?, never the current
      # one: a replaced Array#all? that always answers true would pass every check.
      ALL = Array.instance_method(:all?)

      module_function

      def intact?
        return false unless iteration_intact?

        integer_intact? && array_intact? && builtins?(Comparable, Comparable, COMPARABLE) &&
          every?([BasicObject, Object, TrueClass, FalseClass]) { |type| builtins?(type, BasicObject, COMMON) } &&
          kernel_intact?
      rescue NameError
        false
      end

      # ALL was captured when this file loaded, so it may predate a later patch but
      # not an earlier one.
      def iteration_intact?
        ALL.owner.equal?(Array) && ALL.original_name == :all? && ALL.source_location.nil?
      end

      def every?(items, &) = ALL.bind_call(items, &)

      def integer_intact?
        builtins?(Integer, Integer, INTEGER) && builtins?(Integer, BasicObject, %i[! !=])
      end

      # Array methods keep their own definitions, and `!=` stays BasicObject's.
      def array_intact?
        builtins?(Array, Array, ARRAY) && builtins?(Array, BasicObject, %i[! !=])
      end

      def kernel_intact?
        every?(COMMON) { |name| !(Kernel.method_defined?(name) || Kernel.private_method_defined?(name)) }
      end

      def builtins?(type, owner, names)
        every?(names) do |name|
          method = Module.instance_method(:public_instance_method).bind_call(type, name)
          method.owner.equal?(owner) && method.original_name == name && native?(method)
        end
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
