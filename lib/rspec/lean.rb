# frozen_string_literal: true

require "rspec/core"
require "rspec_lean"
require_relative "lean/version"

module RSpec
  # RSpec entry point for formal verification specifications powered by RSpecLean.
  module Lean
    unless VERSION == RSpecLean::VERSION
      raise RSpecLean::Error, "rspec-lean #{VERSION} requires matching shared code, found #{RSpecLean::VERSION}"
    end

    # Load the adapter only after the shared code passed the version check.
    require "rspec_lean/adapters/rspec"

    Error = RSpecLean::Adapters::RSpec::Error
    DSL = RSpecLean::Adapters::RSpec::DSL

    def self.failure_exception_class = RSpecLean::Adapters::RSpec.failure_class
  end
end

RSpec::Core::ExampleGroup.extend(RSpec::Lean::DSL)
