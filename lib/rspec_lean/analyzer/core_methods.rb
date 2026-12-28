# frozen_string_literal: true

module RSpecLean
  module Analyzer
    # Check dispatch on every verification, including patches loaded from other files.
    module CoreMethods
      INTEGER = %i[+ - * -@ abs to_s < <= > >= == <=>].freeze
      COMMON = %i[! != == equal?].freeze
      COMPARABLE = %i[< <= > >= ==].freeze
      ARRAY = %i[length size sum empty? reverse + include? fetch map select filter reject count any? all? ==
                 join].freeze
      # The checks below iterate with this captured Array#all?, never the current
      # one: a replaced Array#all? that always answers true would pass every check.
      ALL = Array.instance_method(:all?)
      # With YJIT, MRI defines these iterations in <internal:array>, and filter is
      # select's alias. Such a definition passes only while it is the one seen when
      # this file loaded.
      JIT_ARRAY = %i[map select filter].to_h { |name| [name, Array.instance_method(name)] }.freeze
      SAME = UnboundMethod.instance_method(:==)
      # Ruby 4.1 registers BasicObject#=='s C function again on these classes, and
      # moves String#valid_encoding? to <internal:string>.
      RUBY_4_1 = RUBY_VERSION.to_f >= 4.1
      OWN_EQUALITY = { TrueClass => true, FalseClass => true, NilClass => true }.compare_by_identity.freeze
      # For a C method, MRI hashes the function and arity, but not the owner.
      # Compare the immediate Integer hashes without dispatching Integer#==.
      IMPLEMENTATION = UnboundMethod.instance_method(:hash)
      # Methods that MRI may define in Ruby as VM delegates to C, and where.
      DELEGATES = { abs: "<internal:numeric>", "-@": "<internal:numeric>",
                    valid_encoding?: ("<internal:string>" if RUBY_4_1) }.freeze

      module_function

      def intact?
        return false unless iteration_intact?

        integer_intact? && array_intact? && values_intact? && objects_intact? && kernel_intact?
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
        builtins?(Integer, Integer, INTEGER) && builtins?(Integer, BasicObject, %i[! != equal?]) &&
          builtins?(Comparable, Comparable, COMPARABLE)
      end

      def objects_intact?
        # On MRI, BasicObject#== and #equal? share the identity implementation.
        # Check the reference itself before accepting other owners of ==.
        return false if RUBY_4_1 && !SAME.bind_call(public_method_of(BasicObject, :==),
                                                    public_method_of(BasicObject, :equal?))

        every?([BasicObject, Object, TrueClass, FalseClass, NilClass]) { |type| builtins?(type, BasicObject, COMMON) }
      end

      # Array methods keep their own definitions, and `!=` stays BasicObject's.
      def array_intact?
        builtins?(Array, Array, ARRAY) && builtins?(Array, BasicObject, %i[! !=])
      end

      def values_intact?
        builtins?(String, String, %i[+ == to_s codepoints encoding valid_encoding?]) &&
          builtins?(String, BasicObject, %i[! != equal?]) &&
          builtins?(NilClass, NilClass, %i[nil?]) &&
          every?([Integer, String, TrueClass, FalseClass]) { |type| builtins?(type, Kernel, %i[nil?]) }
      end

      def kernel_intact?
        every?(COMMON) { |name| !(Kernel.method_defined?(name) || Kernel.private_method_defined?(name)) }
      end

      def builtins?(type, owner, names)
        every?(names) do |name|
          method = public_method_of(type, name)
          (method.owner.equal?(owner) &&
            ((method.original_name == name && native?(method)) || jit_array?(type, name, method))) ||
            own_equality?(type, name, method)
        end
      end

      def public_method_of(type, name) = Module.instance_method(:public_instance_method).bind_call(type, name)

      # A native owner and name are not enough: define_method can install another C
      # method, such as Comparable#==, or a Symbol's proc under this name. Only the
      # function of BasicObject#==, which objects_intact? also checks, is identity.
      def own_equality?(type, name, method)
        RUBY_4_1 && name == :== && OWN_EQUALITY.key?(type) && method.owner.equal?(type) &&
          method.original_name == name && method.source_location.nil? &&
          IMPLEMENTATION.bind_call(method).equal?(IMPLEMENTATION.bind_call(public_method_of(BasicObject, name)))
      end

      def jit_array?(type, name, method)
        loaded = JIT_ARRAY[name]
        type.equal?(Array) && loaded && loaded.source_location&.first == "<internal:array>" &&
          SAME.bind_call(method, loaded)
      end

      # A Symbol's proc has no source location either, so where MRI defines
      # String#valid_encoding? as a delegate, only the delegate passes.
      def native?(method)
        return !(RUBY_4_1 && method.name == :valid_encoding?) if method.source_location.nil?

        file = DELEGATES[method.name]
        file && method.source_location.first == file && delegate?(method)
      end

      # Ruby source cannot compile to this instruction outside MRI's own files, even
      # when it is evaluated under an <internal:...> file name.
      def delegate?(method)
        return false unless defined?(RubyVM::InstructionSequence)

        code = RubyVM::InstructionSequence.of(method)
        return false unless code

        call, leave, extra = operations(code)
        !extra && call.equal?(:opt_invokebuiltin_delegate_leave) && leave.equal?(:leave)
      end

      # Only the checked ALL and destructuring read the instructions: a replaced
      # Array#grep, #last or #first could make a forged definition look like C.
      def operations(code)
        *, body = code.to_a
        names = []
        every?(body) do |entry|
          name, = entry
          names = [*names, name] if entry.is_a?(Array)
          true
        end
        names
      end
    end
  end
end
