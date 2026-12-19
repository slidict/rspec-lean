# frozen_string_literal: true

# Shared verification namespace.
module RSpecLean
  # Factory constructors for RSpecLean::Result.
  module ResultFactories
    def proved(message: nil)
      new(status: :proved, message: message)
    end

    def unproved(message: nil)
      new(status: :unproved, message: message)
    end

    def counterexample(inputs = nil, message: nil, **keyword_inputs)
      value = inputs.nil? && !keyword_inputs.empty? ? keyword_inputs : inputs
      new(status: :counterexample, counterexample: value, message: message)
    end

    def unsupported(reason, message: nil)
      new(status: :unsupported, reason: reason, message: message)
    end

    def error(message)
      new(status: :error, message: message)
    end
  end

  # Status predicates for RSpecLean::Result instances.
  module ResultPredicates
    def proved?
      status == :proved
    end

    def unproved?
      status == :unproved
    end

    def counterexample?
      status == :counterexample
    end

    def unsupported?
      status == :unsupported
    end

    def error?
      status == :error
    end

    def passed?
      proved?
    end
  end

  # Immutable verification outcome returned by a verifier.
  Result = Data.define(:status, :counterexample, :reason, :message) do
    def initialize(status:, counterexample: nil, reason: nil, message: nil)
      normalized_status = status&.to_sym
      unless RSpecLean::Result::STATUSES.include?(normalized_status)
        raise ArgumentError, "unknown result status: #{status.inspect}"
      end

      super(
        status: normalized_status,
        counterexample: freeze_value(counterexample),
        reason: freeze_value(reason),
        message: freeze_value(message)
      )
    end

    private

    def freeze_value(value)
      return value if value.frozen?

      value.dup.freeze
    end
  end

  Result::STATUSES = %i[proved unproved counterexample unsupported error].freeze
  Result.extend(ResultFactories)
  Result.include(ResultPredicates)
end
