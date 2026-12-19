# frozen_string_literal: true

module RSpecLean
  # A declaration retains the original block without evaluating it.
  Specification = Data.define(:target, :method_name, :parameters, :body, :syntax, :location) do
    def initialize(parameters:, location:, **attributes)
      file, line = location
      super(**attributes, parameters: parameters.dup.freeze, location: [file.dup.freeze, line].freeze)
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
