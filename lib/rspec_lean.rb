# frozen_string_literal: true

require_relative "rspec_lean/version"
require_relative "rspec_lean/errors"
require_relative "rspec_lean/specification"
require_relative "rspec_lean/result"
require_relative "rspec_lean/dsl/specification"
require_relative "rspec_lean/configuration"
require_relative "rspec_lean/failure_formatter"
require_relative "rspec_lean/outcome"
require_relative "rspec_lean/source/source_reader"
require_relative "rspec_lean/parser/ruby_parser"
require_relative "rspec_lean/parser/proof_body"
require_relative "rspec_lean/parser/specification_parser"
require_relative "rspec_lean/source/method_resolver"

# Shared formal verification specification model, DSL, and entry point.
module RSpecLean
  class << self
    def configuration
      @configuration ||= Configuration.new
    end

    def configure
      yield configuration
    end

    def reset_configuration!
      @configuration = Configuration.new
    end

    # Downloads (if not already cached), verifies against the pinned SHA-256
    # checksum, and extracts the official Lean 4 toolchain, returning the path
    # to the `lean` executable. Useful for pre-populating a cache before
    # offline CI runs. `download_timeout` (seconds, nil for no overall limit)
    # bounds the download and extraction.
    def install_lean!(cache_dir: configuration.cache_dir, download_timeout: configuration.download_timeout)
      Prover::Toolchain.install!(cache_dir:, download_timeout:)
    end

    def verify(spec)
      raise SpecificationError, "expected an RSpecLean::Specification" unless spec.is_a?(Specification)
      unless spec.parameters.each_value.all? { |type| IR.type_for(type).is_a?(Symbol) }
        return Result.unsupported("Only Integer, String, RSpecLean::Boolean and [Integer] parameters are supported",
                                  location: spec.location)
      end

      verify_with(configuration.verifier, spec)
    end

    private

    def verify_with(verifier, spec)
      raise VerificationError, "configured verifier must respond to call" unless verifier.respond_to?(:call)

      result = call_verifier(verifier, spec)
      raise VerificationError, "verifier must return an RSpecLean::Result" unless result.is_a?(Result)

      result
    end

    def call_verifier(verifier, spec)
      verifier.call(spec)
    rescue StandardError => e
      raise VerificationError, "verifier failed: #{e.message}", cause: e
    end
  end
end

require_relative "rspec_lean/ir/theorem"
require_relative "rspec_lean/transformer/expression_transformer"
require_relative "rspec_lean/transformer/function_transformer"
require_relative "rspec_lean/analyzer/type_checker"
require_relative "rspec_lean/analyzer/validator"
require_relative "rspec_lean/verifier"
