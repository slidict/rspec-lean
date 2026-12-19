# frozen_string_literal: true

require_relative "../errors"

module RSpecLean
  # Immutable, typed representation shared by the front ends.
  module IR
    Location = Data.define(:file, :line, :column) do
      def initialize(file:, line:, column:)
        raise SpecificationError, "invalid file" unless file.is_a?(String) && !file.empty?
        raise SpecificationError, "invalid line" unless line.is_a?(Integer) && line.positive?
        raise SpecificationError, "invalid column" unless column.is_a?(Integer) && column >= 0

        super(file: file.dup.freeze, line:, column:)
      end
    end

    INTEGER = :integer
    BOOLEAN = :boolean

    Unsupported = Data.define(:ruby_class) do
      def initialize(ruby_class:)
        unless ruby_class.is_a?(Class) && !ruby_class.equal?(Integer)
          raise SpecificationError, "expected an unsupported Ruby class"
        end

        super
      end
    end

    def self.type_for(klass)
      klass.equal?(Integer) ? INTEGER : Unsupported.new(klass)
    end

    # Copy collections before validation so callers retain ownership of their arrays.
    module Node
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
        check([INTEGER, BOOLEAN].include?(type) || type.is_a?(Unsupported), "invalid type")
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
