# frozen_string_literal: true

module RSpecLean
  # Holds runtime configuration for RSpecLean, including the active verifier.
  class Configuration
    DEFAULT_VERIFIER = lambda do |_spec|
      Result.error("Lean verification is not available yet")
    end

    attr_accessor :verifier

    def initialize
      @verifier = DEFAULT_VERIFIER
    end

    def reset!
      @verifier = DEFAULT_VERIFIER
    end
  end
end
