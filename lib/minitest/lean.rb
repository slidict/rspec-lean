# frozen_string_literal: true

require "minitest"
require "rspec_lean"
require_relative "lean/version"

module Minitest
  # Minitest entry point for formal verification specifications powered by RSpecLean.
  module Lean
    unless VERSION == RSpecLean::VERSION
      raise RSpecLean::Error, "minitest-lean #{VERSION} requires matching shared code, found #{RSpecLean::VERSION}"
    end

    # Load the adapter only after the shared code passed the version check.
    require "rspec_lean/adapters/minitest"

    Error = RSpecLean::Adapters::Minitest::Error
    Assertions = RSpecLean::Adapters::Minitest::Assertions
  end
end

Minitest::Assertions.include(Minitest::Lean::Assertions)
