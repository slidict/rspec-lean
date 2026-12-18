# frozen_string_literal: true

require "minitest/lean"

class Calculator
  def add(a, b) = a + b
  def increment(a) = a + 1
  def max(a, b) = a >= b ? a : b
  def absolute(a) = a < 0 ? -a : a
end

# Minimal host including Minitest::Assertions for adapter parity checks.
class MinitestProofHost
  include Minitest::Assertions

  attr_accessor :assertions

  def initialize
    @assertions = 0
  end

  def self.shared_dsl_block
    proc do
      forall a: Integer, b: Integer
      requires { |a, b| a >= 0 && b >= 0 }
      ensures { |r| r >= 0 }
      ensures { |r, a, b| r == a + b }
      returns { |a, b| a + b }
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
  end
end
