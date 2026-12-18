# frozen_string_literal: true

require "rspec/core"
require_relative "lean/version"
require_relative "../rspec_lean"

module RSpec
  # RSpec adapter for formal verification specifications powered by RSpecLean.
  module Lean
    class Error < RSpecLean::Error; end

    # Example-group DSL methods added to RSpec example groups.
    module DSL
      def prove(method_name, *metadata, &block)
        spec = RSpecLean::Dsl::Specification.build(described_class, method_name, &block)
        it("proves ##{method_name}", *metadata) do
          RSpecLean::Outcome.evaluate(spec) do |message|
            raise RSpec::Lean.failure_exception_class, message
          end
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
