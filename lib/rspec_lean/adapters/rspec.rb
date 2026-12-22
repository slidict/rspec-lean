# frozen_string_literal: true

require "rspec/core"
require "rspec_lean"

module RSpecLean
  module Adapters
    # RSpec adapter. `prove` registers one example per declaration. The example
    # passes only when the verifier proves the declaration; the proof block and
    # its matchers never run.
    #
    # Unproved, counterexample and unsupported results fail the example with
    # an expectation failure. An error result (Lean missing, timeout, crash)
    # raises RSpecLean::VerificationError. RSpec has no separate error status
    # for examples, so it reports that exception as a failure.
    module RSpec
      # Raised as the failure when rspec-expectations is not loaded.
      class Error < RSpecLean::Error; end

      # Example-group methods.
      module DSL
        def prove(method_name, *metadata, **types, &body)
          raise RSpecLean::SpecificationError, "metadata must be Symbols" unless metadata.all?(Symbol)

          site = caller_locations(1, 1).first
          spec = RSpecLean::Dsl::Specification.build(
            target: described_class, method_name:, parameters: types, body:, syntax: :rspec,
            location: [site.path, site.lineno]
          )
          it("proves #{spec.method_label}", *metadata, caller: caller) do
            RSpecLean::Outcome.evaluate(spec) { |message| raise RSpecLean::Adapters::RSpec.failure_class, message }
          end
        end
      end

      def self.failure_class
        if defined?(::RSpec::Expectations::ExpectationNotMetError)
          ::RSpec::Expectations::ExpectationNotMetError
        else
          Error
        end
      end
    end
  end
end
