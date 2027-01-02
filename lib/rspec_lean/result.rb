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
      # Keyword inputs can include a parameter named location. Only the
      # positional form leaves that keyword free for source metadata.
      location = keyword_inputs[:location] unless inputs.nil?
      value = inputs.nil? && !keyword_inputs.empty? ? keyword_inputs : inputs
      new(status: :counterexample, counterexample: value, message:, location:)
    end

    # location is [file, line] or [file, line, column] of the unsupported source.
    def unsupported(reason, message: nil, location: nil)
      new(status: :unsupported, reason: reason, message: message, location: location)
    end

    # reason names the failure, such as :lean_unavailable, :timeout or :crashed.
    def error(message, reason: nil)
      new(status: :error, message: message, reason: reason)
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
  Result = Data.define(:status, :counterexample, :reason, :message, :location) do
    def initialize(status:, counterexample: nil, reason: nil, message: nil, location: nil)
      normalized_status = status&.to_sym
      unless RSpecLean::Result::STATUSES.include?(normalized_status)
        raise ArgumentError, "unknown result status: #{status.inspect}"
      end

      values = { counterexample:, reason:, message:, location: }.transform_values { |value| freeze_value(value) }
      super(status: normalized_status, **values)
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
