# frozen_string_literal: true

# Shared verification namespace.
module RSpecLean
  # Pure helpers for normalizing specification data.
  module SpecificationHelpers
    module_function

    def normalize_attributes(attributes)
      validate_identity!(attributes[:target], attributes[:method_name])
      attributes.merge(
        method_name: attributes[:method_name].to_sym,
        parameters: freeze_parameters(attributes[:parameters]),
        preconditions: freeze_clauses(attributes.fetch(:preconditions, [])),
        postconditions: freeze_clauses(attributes.fetch(:postconditions, [])),
        returns: attributes[:returns]
      )
    end

    def validate_identity!(target, method_name)
      raise SpecificationError, "target must be a Class" unless target.is_a?(Class)
      raise SpecificationError, "method_name must be present" if method_name.nil? || method_name.to_s.empty?
    end

    def freeze_parameters(parameters)
      raise SpecificationError, "parameters must be a Hash" unless parameters.is_a?(Hash)

      parameters.each_with_object({}) do |(name, type), normalized|
        normalized[name.to_sym] = type
      end.freeze
    end

    def freeze_clauses(clauses)
      Array(clauses).dup.freeze
    end
  end

  # Value-based equality and hashing for immutable specifications.
  module SpecificationComparison
    def ==(other)
      other.is_a?(Specification) && comparison_key == other.comparison_key &&
        returns.equal?(other.returns) &&
        same_clauses?(preconditions, other.preconditions) &&
        same_clauses?(postconditions, other.postconditions)
    end
    alias eql? ==

    def hash
      [comparison_key, preconditions.map(&:object_id), postconditions.map(&:object_id), returns.object_id].hash
    end

    protected

    def comparison_key
      [target, method_name, parameters.to_a]
    end

    private

    def same_clauses?(left, right)
      left.size == right.size && left.each_index.all? { |index| left[index].equal?(right[index]) }
    end
  end

  # Immutable specification describing a Ruby method proof obligation.
  Specification = Data.define(
    :target,
    :method_name,
    :parameters,
    :preconditions,
    :postconditions,
    :returns
  ) do
    def initialize(**attributes)
      super(**SpecificationHelpers.normalize_attributes(attributes))
    end
  end

  Specification.include(SpecificationComparison)
end
