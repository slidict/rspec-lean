# frozen_string_literal: true

require_relative "../errors"

module RSpecLean
  # Immutable, typed representation shared by the front ends.
  module IR
    # Some Ruby 3.2 versions skip initialization in Data#with.
    module ValidatedCopy
      def with(**changes)
        self.class.new(**to_h, **changes)
      end
    end

    Location = Data.define(:file, :line, :column) do
      include ValidatedCopy

      def initialize(file:, line:, column:)
        raise SpecificationError, "invalid file" unless file.is_a?(String) && !file.empty?
        raise SpecificationError, "invalid line" unless line.is_a?(Integer) && line.positive?
        raise SpecificationError, "invalid column" unless column.is_a?(Integer) && column >= 0

        super(file: file.dup.freeze, line:, column:)
      end
    end

    INTEGER = :integer
    BOOLEAN = :boolean
    # An Array whose elements are all Integers. Other element types are unsupported.
    INTEGER_ARRAY = :integer_array
    VALUE_TYPES = [INTEGER, BOOLEAN, INTEGER_ARRAY].freeze

    Unsupported = Data.define(:ruby_class) do
      include ValidatedCopy

      def initialize(ruby_class:)
        unless ruby_class.is_a?(Class) && !ruby_class.equal?(Integer)
          raise SpecificationError, "expected an unsupported Ruby class"
        end

        super
      end
    end

    # `klass` is a Class, or a one-element Array holding the element Class.
    def self.type_for(klass)
      return INTEGER if klass.equal?(Integer)
      return INTEGER_ARRAY if klass.is_a?(Array) && klass.size == 1 && klass.first.equal?(Integer)

      Unsupported.new(klass.is_a?(Array) ? Array : klass)
    end

    # Copy collections before validation so callers retain ownership of their arrays.
    module Node
      include ValidatedCopy

      def ==(other)
        other.instance_of?(self.class) && structure == other.structure
      end
      alias eql? ==

      def hash
        [self.class, structure].hash
      end

      protected

      def structure
        to_h.except(:location)
      end

      private

      def initialize(location: nil, **fields)
        check(location.nil? || location.is_a?(Location), "invalid location")
        fields.transform_values! { |value| value.is_a?(Array) ? value.dup.freeze : value }
        super(**fields, location:)
        validate
      rescue ArgumentError => e
        raise SpecificationError, e.message
      end

      def check(valid, message)
        raise SpecificationError, message unless valid
      end

      def check_name(name)
        check(name.is_a?(Symbol) && !name.empty?, "expected a name")
      end

      def check_type(type)
        check(VALUE_TYPES.include?(type) || type.is_a?(Unsupported), "invalid type")
      end

      def check_list(items, kind)
        check(items.is_a?(Array) && items.all?(kind), "expected a list of #{kind}")
      end
    end

    Parameter = Data.define(:name, :type, :location) do
      include Node

      def validate
        check_name(name)
        check_type(type)
      end
    end
  end
end
