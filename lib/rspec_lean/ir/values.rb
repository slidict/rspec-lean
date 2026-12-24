# frozen_string_literal: true

require_relative "types"

module RSpecLean
  # Value types shared by both assertion grammars.
  module IR
    # Expressions expose their inferred type and can be checked in a lexical scope.
    module Expression
      include Node

      def check_scope(scope, target)
        each_child { |child| child.check_scope(scope, target) }
      end

      # Array literals and method arguments store their children in lists.
      def each_child(&block)
        to_h.each_value do |field|
          if field.is_a?(Array)
            field.each(&block)
          elsif field.is_a?(Expression)
            yield field
          end
        end
      end

      private

      def operand(expr, expected = nil)
        check(expr.is_a?(Expression), "expected an expression")
        check(expr.type == expected, "expected #{expected}") if expected
      end
    end

    Literal = Data.define(:value, :location) do
      include Expression

      def initialize(value:, location: nil)
        # Own the bytes and discard any singleton methods on the caller's String.
        super(value: value.is_a?(String) ? String.new(value) : value, location:)
      end

      def type
        case value
        when Integer then INTEGER
        when TrueClass, FalseClass then BOOLEAN
        when NilClass then NIL_TYPE
        when String then STRING
        end
      end

      def validate
        check(type, "unsupported literal")
        return unless type == STRING

        check(value.encoding == Encoding::UTF_8 && value.valid_encoding?, "expected valid UTF-8")
        value.freeze
      end
    end

    # Insert explicit Option constructors at branch joins and comparisons.
    Lift = Data.define(:argument, :type, :location) do
      include Expression

      def validate
        operand(argument)
        check(OPTIONAL.value?(type) && [NIL_TYPE, OPTIONAL.key(type)].include?(argument.type), "invalid lift")
      end
    end

    def self.align(left, right)
      pair = [left, right]
      return pair unless pair.all?(Expression)

      types = pair.map(&:type)
      return pair if types.uniq.one?

      option = common_option(types)
      return pair unless option

      pair.map { |arg| arg.type == option ? arg : Lift.new(arg, option, arg.location) }
    end

    def self.common_option(types)
      existing = types.find { |type| OPTIONAL.value?(type) }
      return existing if existing

      OPTIONAL[(types - [NIL_TYPE]).first] if types.include?(NIL_TYPE)
    end
    private_class_method :common_option
  end
end
