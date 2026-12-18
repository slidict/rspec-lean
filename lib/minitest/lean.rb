# frozen_string_literal: true

require "minitest"
require "rspec_lean"
require_relative "lean/version"

module Minitest
  # Minitest adapter for formal verification specifications powered by RSpecLean.
  module Lean
    unless VERSION == RSpecLean::VERSION
      raise RSpecLean::Error, "minitest-lean #{VERSION} requires matching shared code, found #{RSpecLean::VERSION}"
    end

    class Error < RSpecLean::Error; end

    # Assertion helpers mixed into Minitest::Assertions.
    module Assertions
      def assert_proof(target, method_name, **types, &body)
        site = caller_locations(1, 1).first
        spec = RSpecLean::Dsl::Specification.build(
          target:, method_name:, parameters: types, body:, syntax: :minitest, location: [site.path, site.lineno]
        )
        RSpecLean::Outcome.evaluate(spec) { |message| flunk(message) }
        assert(true)
      end
    end
  end
end

Minitest::Assertions.include(Minitest::Lean::Assertions)
