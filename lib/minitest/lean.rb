# frozen_string_literal: true

require "minitest"
require_relative "lean/version"
require_relative "../rspec_lean"

module Minitest
  # Minitest adapter for formal verification specifications powered by RSpecLean.
  module Lean
    class Error < RSpecLean::Error; end

    # Assertion helpers mixed into Minitest::Assertions.
    module Assertions
      def assert_proof(target, method_name, &block)
        spec = RSpecLean::Dsl::Specification.build(target, method_name, &block)
        RSpecLean::Outcome.evaluate(spec) { |message| flunk(message) }
        assert(true)
      end
    end
  end
end

Minitest::Assertions.include(Minitest::Lean::Assertions)
