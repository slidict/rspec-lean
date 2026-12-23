# frozen_string_literal: true

module RSpecLean
  # A declaration retains the original block without evaluating it.
  Specification = Data.define(:target, :method_name, :parameters, :body, :syntax, :location, :kind) do
    def initialize(parameters:, location:, kind: :instance, **attributes)
      raise SpecificationError, "unknown method kind" unless Specification::KINDS.include?(kind)

      file, line = location
      types = parameters.transform_values { |type| type.is_a?(Array) ? type.dup.freeze : type }
      super(**attributes, parameters: types.freeze, location: [file.dup.freeze, line].freeze, kind:)
    end

    # Some Ruby 3.2 versions skip initialization in Data#with.
    def with(**changes)
      self.class.new(**to_h, **changes)
    end

    def singleton?
      kind == :singleton
    end

    def instance?
      kind == :instance
    end

    def method_label
      "#{singleton? ? '.' : '#'}#{method_name}"
    end

    def label
      "#{target}#{method_label}"
    end

    def ==(other)
      other.is_a?(Specification) && body.equal?(other.body) && comparison_key == other.comparison_key
    end
    alias_method :eql?, :==

    def hash
      [comparison_key, body.object_id].hash
    end

    protected

    def comparison_key
      [target, method_name, kind, parameters.to_a, syntax, location]
    end
  end
  Specification::KINDS = %i[instance singleton].freeze
end
