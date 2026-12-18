# frozen_string_literal: true

class Calculator
  def add(a, b) = a + b
  def increment(a) = a + 1
  def max(a, b) = a >= b ? a : b
  def absolute(a) = a < 0 ? -a : a
end

RSpec.describe RSpecLean, ".verify default verifier" do
  around do |example|
    previous = described_class.configuration.verifier
    example.run
  ensure
    described_class.configuration.verifier = previous
  end

  it "uses a default verifier that returns an error result and never passes" do
    spec = RSpecLean::Dsl::Specification.build(Calculator, :increment) do
      forall a: Integer
      returns { |a| a + 1 }
    end
    described_class.reset_configuration!
    result = described_class.verify(spec)

    expect(result).to be_error
    expect(result).not_to be_passed
    expect(result.message).to include("not available yet")
  end
end

RSpec.describe RSpecLean, ".verify custom verifier" do
  around do |example|
    previous = described_class.configuration.verifier
    example.run
  ensure
    described_class.configuration.verifier = previous
  end

  it "delegates to configuration.verifier and validates the returned Result" do
    spec = RSpecLean::Dsl::Specification.build(Calculator, :increment) do
      forall a: Integer
      returns { |a| a + 1 }
    end
    described_class.configuration.verifier = lambda do |received|
      RSpecLean::Result.proved(message: received.method_name.to_s)
    end
    result = described_class.verify(spec)

    expect(result).to be_proved
    expect(result.message).to eq("increment")
  end
end

RSpec.describe RSpecLean, ".verify error handling" do
  around do |example|
    previous = described_class.configuration.verifier
    example.run
  ensure
    described_class.configuration.verifier = previous
  end

  it "raises SpecificationError for non-Specification input and VerificationError for invalid verifier output" do
    spec = RSpecLean::Dsl::Specification.build(Calculator, :increment) do
      forall a: Integer
      returns { |a| a + 1 }
    end
    described_class.configuration.verifier = ->(_received) { :not_a_result }

    expect { described_class.verify(:not_a_spec) }.to raise_error(RSpecLean::SpecificationError)
    expect { described_class.verify(spec) }.to raise_error(RSpecLean::VerificationError)
  end
end
