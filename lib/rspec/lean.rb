# frozen_string_literal: true

require "rspec/core"
require "rspec_lean"
require_relative "lean/version"

module RSpec
  # RSpec adapter for formal verification specifications powered by RSpecLean.
  module Lean
    unless VERSION == RSpecLean::VERSION
      raise RSpecLean::Error, "rspec-lean #{VERSION} requires matching shared code, found #{RSpecLean::VERSION}"
    end

    class Error < RSpecLean::Error; end

    # Example-group DSL methods added to RSpec example groups.
    module DSL
      def prove(method_name, *metadata, **types, &body)
        raise RSpecLean::SpecificationError, "metadata must be Symbols" unless metadata.all?(Symbol)

        site = caller_locations(1, 1).first
        spec = RSpecLean::Dsl::Specification.build(
          target: described_class, method_name:, parameters: types, body:, syntax: :rspec,
          location: [site.path, site.lineno]
        )
        it("proves ##{method_name}", *metadata, caller: caller) do
          RSpecLean::Outcome.evaluate(spec) { |message| raise RSpec::Lean.failure_exception_class, message }
        end
      end
    end

    def self.failure_exception_class
      if defined?(RSpec::Expectations::ExpectationNotMetError)
        RSpec::Expectations::ExpectationNotMetError
      else
        Error
      end
    end
  end
end

RSpec::Core::ExampleGroup.extend(RSpec::Lean::DSL)
