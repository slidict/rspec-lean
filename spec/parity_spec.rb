# frozen_string_literal: true

require "minitest/lean"
require "rspec/core/sandbox"
require_relative "support/calculator"

# Minimal host including Minitest::Assertions for adapter parity checks.
class MinitestProofHost
  include Minitest::Assertions

  attr_accessor :assertions

  def initialize
    @assertions = 0
  end

  CLAUSES = {
    precondition: ->(a, b) { a >= 0 && b >= 0 },
    non_negative: ->(result) { result >= 0 },
    exact_sum: ->(result, a, b) { result == a + b },
    expected_return: ->(a, b) { a + b }
  }.freeze

  def self.shared_dsl_block
    clauses = CLAUSES
    proc do
      forall a: Integer, b: Integer
      requires(&clauses[:precondition])
      ensures(&clauses[:non_negative])
      ensures(&clauses[:exact_sum])
      returns(&clauses[:expected_return])
    end
  end
end

RSpec.describe "RSpec and Minitest specification parity" do
  around do |example|
    previous = RSpecLean.configuration.verifier
    example.run
  ensure
    RSpecLean.configuration.verifier = previous
  end

  it "builds equal Specification values from the same DSL block via prove and assert_proof" do
    captured = []
    RSpecLean.configuration.verifier = lambda do |spec|
      captured << spec
      RSpecLean::Result.proved
    end
    dsl_block = MinitestProofHost.shared_dsl_block

    RSpec::Core::Sandbox.sandboxed do
      RSpec.describe(Calculator) { prove(:add, &dsl_block) }.run(RSpec::Core::NullReporter)
    end
    MinitestProofHost.new.assert_proof(Calculator, :add, &dsl_block)

    expect(captured.size).to eq(2)
    expect(captured[0]).to eq(captured[1])
    expect(captured[0].hash).to eq(captured[1].hash)
  end
end
