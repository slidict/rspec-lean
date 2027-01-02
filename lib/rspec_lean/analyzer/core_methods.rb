# frozen_string_literal: true

module RSpecLean
  module Analyzer
    # Check dispatch on every verification, including patches loaded from other files.
    # rubocop:disable-next Metrics/ModuleLength
    module CoreMethods
      INTEGER = %i[+ - * / % div modulo -@ abs bit_length to_s < <= > >= == <=> zero? even? odd?].freeze
      NUMERIC = %i[positive? negative?].freeze
      COMMON = %i[! != == equal?].freeze
      COMPARABLE = %i[< <= > >= == clamp between?].freeze
      ARRAY = %i[length size sum empty? reverse + include? fetch map select filter reject count any? all? ==
                 join min max].freeze
      # The checks below iterate with this captured Array#all?, never the current
      # one: a replaced Array#all? that always answers true would pass every check.
      ALL = Array.instance_method(:all?)
      # With YJIT, MRI defines these iterations in <internal:array>, and filter is
      # select's alias. Such a definition passes only while it is the one seen when
      # this file loaded.
      JIT_ARRAY = %i[map select filter].to_h { |name| [name, Array.instance_method(name)] }.freeze
      SAME = UnboundMethod.instance_method(:==)
      # Compare owners, names and opcodes without invoking their own equality methods.
      IDENTITY = BasicObject.instance_method(:equal?)
      RUBY_4_1 = RUBY_VERSION.to_f >= 4.1
      # For a C method, MRI hashes the function and arity, but not the owner.
      # Compare the immediate Integer hashes without dispatching Integer#==.
      IMPLEMENTATION = UnboundMethod.instance_method(:hash)
      # Methods that MRI may define in Ruby as VM delegates to C, and where.
      DELEGATES = { abs: "<internal:numeric>", bit_length: "<internal:numeric>", "-@": "<internal:numeric>",
                    zero?: "<internal:numeric>", even?: "<internal:numeric>", odd?: "<internal:numeric>",
                    positive?: "<internal:numeric>", negative?: "<internal:numeric>",
                    valid_encoding?: ("<internal:string>" if RUBY_4_1) }.freeze

      module_function

      def intact?
        return false unless references_intact?

        integer_intact? && array_intact? && values_intact? && objects_intact? && kernel_intact?
      rescue NameError
        false
      end

      def identical?(left, right) = IDENTITY.bind_call(left, right)

      # MRI uses the same C function for BasicObject#== and #equal?. Check both
      # against the captured method before using it to recognize other owners.
      def references_intact?
        return false if IDENTITY.source_location
        return false unless SAME.bind_call(IDENTITY, public_method_of(BasicObject, :equal?))
        # A Symbol's proc installed before this file loaded passes both checks above.
        return false if identical?(:equal?, :==)
        return false unless iteration_intact?

        return true unless RUBY_4_1

        SAME.bind_call(IDENTITY, public_method_of(BasicObject, :==))
      end

      # ALL was captured when this file loaded, so it may predate a later patch but
      # not an earlier one.
      def iteration_intact?
        identical?(ALL.owner, Array) && identical?(ALL.original_name, :all?) && ALL.source_location.nil?
      end

      def every?(items, &) = ALL.bind_call(items, &)

      def integer_intact?
        builtins?(Integer, Integer, INTEGER) && builtins?(Integer, BasicObject, %i[! != equal?]) &&
          builtins?(Integer, Numeric, NUMERIC) && builtins?(Numeric, Numeric, NUMERIC) &&
          builtins?(Integer, Comparable, %i[clamp between?]) && builtins?(Comparable, Comparable, COMPARABLE)
      end

      def objects_intact?
        every?([BasicObject, Object, TrueClass, FalseClass, NilClass]) { |type| builtins?(type, BasicObject, COMMON) }
      end

      # Array methods keep their own definitions, and `!=` stays BasicObject's.
      def array_intact?
        builtins?(Array, Array, ARRAY) && builtins?(Array, BasicObject, %i[! !=])
      end

      def values_intact?
        builtins?(String, String, %i[+ == to_s codepoints bytesize encoding valid_encoding?]) && encoding_intact? &&
          builtins?(String, BasicObject, %i[! != equal?]) &&
          builtins?(NilClass, NilClass, %i[nil?]) &&
          every?([Integer, String, TrueClass, FalseClass]) { |type| builtins?(type, Kernel, %i[nil?]) }
      end

      # The proc of "x".method(:valid_encoding?) exposes the delegate's location and
      # instructions, but always answers for "x". Only the real method tells these apart.
      def encoding_intact?
        return true unless RUBY_4_1

        method = public_method_of(String, :valid_encoding?)
        identical?(method.bind_call("x"), true) && identical?(method.bind_call("\xFF"), false)
      end

      def kernel_intact?
        every?(COMMON) { |name| !(Kernel.method_defined?(name) || Kernel.private_method_defined?(name)) }
      end

      def builtins?(type, owner, names)
        every?(names) do |name|
          method = public_method_of(type, name)
          (identical?(method.owner, owner) &&
            ((identical?(method.original_name, name) && native?(method)) || jit_array?(type, name, method))) ||
            own_equality?(type, name, method)
        end
      end

      def public_method_of(type, name) = Module.instance_method(:public_instance_method).bind_call(type, name)

      # Ruby 4.1 registers BasicObject#=='s C function again on these classes.
      def equality_owner?(type)
        identical?(type, TrueClass) || identical?(type, FalseClass) || identical?(type, NilClass)
      end

      # define_method can also install Comparable#== or a Symbol's proc under this name.
      def own_equality?(type, name, method)
        RUBY_4_1 && identical?(name, :==) && equality_owner?(type) && identical?(method.owner, type) &&
          identical?(method.original_name, name) && method.source_location.nil? &&
          identical?(IMPLEMENTATION.bind_call(method), IMPLEMENTATION.bind_call(IDENTITY))
      end

      def jit_array?(type, name, method)
        loaded = JIT_ARRAY[name]
        return false unless identical?(type, Array) && loaded&.source_location

        file, = loaded.source_location
        file == "<internal:array>" && SAME.bind_call(method, loaded)
      end

      # A Symbol's proc has no source location either, so where MRI defines
      # String#valid_encoding? as a delegate, only the delegate passes.
      def native?(method)
        location = method.source_location
        return false if RUBY_4_1 && identical?(method.name, :valid_encoding?) && location.nil?
        return true unless location

        expected = DELEGATES[method.name]
        file, = location
        expected && file == expected && delegate?(method)
      end

      # Ruby source cannot compile to these instructions outside MRI's own files,
      # even when it is evaluated under an <internal:...> file name. MRI emits
      # opt_invokebuiltin_delegate_leave normally and opt_invokebuiltin_delegate
      # when tracing or coverage is enabled.
      def delegate?(method)
        return false unless defined?(RubyVM::InstructionSequence)

        code = RubyVM::InstructionSequence.of(method)
        return false unless code

        *, body = code.to_a
        delegate_body?(body)
      end

      def delegate_op?(name)
        identical?(name, :opt_invokebuiltin_delegate_leave) || identical?(name, :opt_invokebuiltin_delegate)
      end

      def delegate_step(expected, name)
        return :leave if identical?(expected, :delegate) && delegate_op?(name)
        return :done if identical?(expected, :leave) && identical?(name, :leave)

        nil
      end

      # Ignore line numbers and event markers before destructuring instructions.
      # Only the checked ALL and destructuring read the arrays.
      def delegate_body?(body)
        expected = :delegate
        every?(body) do |entry|
          next true unless entry.is_a?(Array)

          name, = entry
          expected = delegate_step(expected, name)
        end && identical?(expected, :done)
      end
    end
  end
end
