# frozen_string_literal: true

module RSpecLean
  # Holds runtime configuration for RSpecLean, including the active verifier.
  class Configuration
    DEFAULT_VERIFIER = lambda do |_spec|
      Result.unsupported("Lean verification is not implemented yet")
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
