# frozen_string_literal: true

require "minitest"
require "rspec_lean"

module RSpecLean
  module Adapters
    # Minitest adapter. `assert_proof` passes only when the verifier proves the
    # declaration; the proof block and its assertions never run.
    #
    # Unproved, counterexample and unsupported results fail with
    # Minitest::Assertion. An error result (Lean missing, timeout, crash)
    # raises RSpecLean::VerificationError, which Minitest reports as an error.
    module Minitest
      # Raised for adapter-specific errors.
      class Error < RSpecLean::Error; end

      # Assertion methods mixed into Minitest::Assertions.
      module Assertions
        def assert_proof(target, method_name, **types, &body)
          site = caller_locations(1, 1).first
          spec = RSpecLean::Dsl::Specification.build(
            target:, method_name:, parameters: types, body:, syntax: :minitest, location: [site.path, site.lineno]
          )
          RSpecLean::Outcome.evaluate(spec) { |message| flunk(message) }
          # Count the proof as one assertion, only after it was proved.
          assert(true)
        end
      end
    end
  end
end
