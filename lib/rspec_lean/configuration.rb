# frozen_string_literal: true

module RSpecLean
  # Holds runtime configuration for RSpecLean, including the active verifier.
  #
  # The default verifier is the Lean pipeline. It reads `lean` (the Lean
  # executable, found on PATH unless it is a path, or automatically downloaded
  # into `cache_dir` when `auto_download` is enabled), `timeout` (seconds
  # per Lean run) and `download_timeout` (seconds allowed for a first-time
  # download of Lean, nil for no overall limit) when each specification is
  # verified.
  class Configuration
    DEFAULT_LEAN = "lean"
    DEFAULT_TIMEOUT = 10

    attr_accessor :verifier, :lean, :timeout, :auto_download, :cache_dir, :download_timeout

    def initialize
      reset!
    end

    def reset!
      @lean = DEFAULT_LEAN
      @timeout = DEFAULT_TIMEOUT
      @auto_download = nil
      @cache_dir = nil
      @download_timeout = nil
      @verifier = method(:verify_with_lean)
    end

    # The only place that starts processes: a Prover::Runner per verification.
    def verify_with_lean(spec)
      return Result.unsupported("Modified core methods", location: spec.location) unless Analyzer::CoreMethods.intact?

      Verifier.new(prover: Prover::Runner.new(timeout:, lean:, auto_download:, cache_dir:, download_timeout:)).call(spec)
    end
  end
end
