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
end

RSpec.describe "RSpec and Minitest specification parity" do
  it "records matching distance declarations" do
    previous = RSpecLean.configuration.verifier
    captured = []
    RSpecLean.configuration.verifier = lambda do |spec|
      captured << spec
      RSpecLean::Result.proved
    end
    RSpec::Core::Sandbox.sandboxed do
      RSpec.describe(Calculator) do
        prove :distance, a: Integer, b: Integer do |a, b|
          expect(subject.distance(a, b)).to eq((a - b).abs)
        end
      end.run(RSpec::Core::NullReporter)
    end
    MinitestProofHost.new.assert_proof(Calculator, :distance, a: Integer, b: Integer) do |a, b|
      assert_equal((a - b).abs, Calculator.new.distance(a, b))
    end

    expect(captured.map(&:syntax)).to eq(%i[rspec minitest])
    expect(captured).to all(have_attributes(target: Calculator, method_name: :distance,
                                            parameters: { a: Integer, b: Integer }))
  ensure
    RSpecLean.configuration.verifier = previous
  end
end

RSpec.describe "RSpec and Minitest singleton and keyword parity" do
  let(:mod) { Module.new { module_function; def shift(base, delta:) = base + delta } } # rubocop:disable Style/Semicolon

  it "records matching singleton and keyword declarations across both frameworks" do
    previous = RSpecLean.configuration.verifier
    captured = []
    RSpecLean.configuration.verifier = ->(spec) { (captured << spec) && RSpecLean::Result.proved }
    target = mod
    RSpec::Core::Sandbox.sandboxed do
      RSpec.describe(target) do
        prove ".shift", base: Integer, delta: Integer do |base, delta|
          expect(described_class.shift(base, delta:)).to eq(base + delta)
        end
      end.run(RSpec::Core::NullReporter)
    end
    MinitestProofHost.new.assert_proof(target, ".shift", base: Integer, delta: Integer) do |base, delta|
      assert_equal(base + delta, target.shift(base, delta:))
    end
    expect(captured.map(&:syntax)).to eq(%i[rspec minitest])
    expect(captured).to all(have_attributes(target:, method_name: :shift, kind: :singleton,
                                            parameters: { base: Integer, delta: Integer }))
  ensure
    RSpecLean.configuration.verifier = previous
  end
end
