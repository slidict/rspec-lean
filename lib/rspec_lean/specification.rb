# frozen_string_literal: true

module RSpecLean
  # A declaration retains the original block without evaluating it.
  Specification = Data.define(:target, :method_name, :parameters, :body, :syntax, :location) do
    def initialize(parameters:, location:, **attributes)
      file, line = location
      types = parameters.transform_values { |type| type.is_a?(Array) ? type.dup.freeze : type }
      super(**attributes, parameters: types.freeze, location: [file.dup.freeze, line].freeze)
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
      [target, method_name, parameters.to_a, syntax, location]
    end
  end
end
