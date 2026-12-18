# frozen_string_literal: true

require "rspec/core/sandbox"

# Fixture class used by specification and adapter tests.
class Calculator
  def add(left, right) = left + right
  def increment(value) = value + 1
  def max(left, right) = [left, right].max
  def absolute(number) = number.negative? ? -number : number
end

# Runs an isolated RSpec example group using `prove` inside RSpec::Core::Sandbox.
module RSpecProofRunner
  module_function

  def run(target, method_name, &block)
    RSpec::Core::Sandbox.sandboxed do
      group = RSpec.describe(target) { prove(method_name, &block) }
      group.run(RSpec::Core::NullReporter)
      group
    end
  end

  def execute(target, method_name, &)
    run(target, method_name, &).examples.first.execution_result
  end
end

RSpec.describe RSpec::Lean do
  it "has a version number and Error subclassing StandardError" do
    expect(RSpec::Lean::VERSION).not_to be_nil
    expect(RSpec::Lean::Error).to be < StandardError
  end
end

RSpec.describe RSpec::Lean, "prove adapter" do
  around do |example|
    previous = RSpecLean.configuration.verifier
    example.run
  ensure
    RSpecLean.configuration.verifier = previous
  end

  it "registers one example with described_class as target and passes when proved" do
    captured = nil
    RSpecLean.configuration.verifier = lambda do |spec|
      captured = spec
      RSpecLean::Result.proved
    end
    group = RSpecProofRunner.run(Calculator, :add) do
      forall a: Integer, b: Integer
      returns { |a, b| a + b }
    end

    expect(group.examples.size).to eq(1)
    expect([captured.target, captured.method_name]).to eq([Calculator, :add])
    expect(group.examples.first.execution_result.status).to eq(:passed)
  end

  it "raises SpecificationError at definition time for invalid specifications" do
    expect { RSpecProofRunner.run(Calculator, :add) { returns { |a, b| a + b } } }
      .to raise_error(RSpecLean::SpecificationError)
  end
end

RSpec.describe RSpec::Lean, "non-proved failure statuses" do
  around do |example|
    previous = RSpecLean.configuration.verifier
    example.run
  ensure
    RSpecLean.configuration.verifier = previous
  end

  it "fails with status name, counterexample inputs, or unsupported reason" do
    [
      [RSpecLean::Result.unproved, ["unproved"]],
      [RSpecLean::Result.counterexample(a: -1, b: 2), ["counterexample", "a=-1", "b=2"]],
      [RSpecLean::Result.unsupported("Float is not supported"), ["unsupported", "Float is not supported"]]
    ].each do |result, expected_fragments|
      RSpecLean.configuration.verifier = ->(_spec) { result }
      execution = RSpecProofRunner.execute(Calculator, :add) do
        forall a: Integer, b: Integer
        returns { |a, b| a + b }
      end

      expect(execution.status).to eq(:failed)
      expected_fragments.each { |fragment| expect(execution.exception.message).to include(fragment) }
    end
  end
end

RSpec.describe RSpec::Lean, "error status" do
  around do |example|
    previous = RSpecLean.configuration.verifier
    example.run
  ensure
    RSpecLean.configuration.verifier = previous
  end

  it "raises RSpecLean::VerificationError when verifier returns error" do
    RSpecLean.configuration.verifier = ->(_spec) { RSpecLean::Result.error("Lean failed") }
    execution = RSpecProofRunner.execute(Calculator, :add) do
      forall a: Integer, b: Integer
      returns { |a, b| a + b }
    end

    expect(execution.status).to eq(:failed)
    expect(execution.exception).to be_a(RSpecLean::VerificationError)
    expect(execution.exception.message).to include("Lean failed")
  end
end
