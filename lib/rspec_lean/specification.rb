# frozen_string_literal: true

# Shared verification namespace.
module RSpecLean
  # Pure helpers for normalizing and comparing specification data.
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

    def clause_identity(clause)
      return clause unless clause.is_a?(Proc)

      if defined?(RubyVM::InstructionSequence)
        iseq = RubyVM::InstructionSequence.of(clause)
        return iseq if iseq
      end

      clause.source_location || clause
    end
  end

  # Value-based equality and hashing for immutable specifications.
  module SpecificationComparison
    def ==(other)
      other.is_a?(Specification) && comparison_key == other.comparison_key
    end
    alias eql? ==

    def hash
      comparison_key.hash
    end

    protected

    def comparison_key
      [
        target,
        method_name,
        parameters.to_a,
        preconditions.map { |clause| SpecificationHelpers.clause_identity(clause) },
        postconditions.map { |clause| SpecificationHelpers.clause_identity(clause) },
        SpecificationHelpers.clause_identity(returns)
      ]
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
