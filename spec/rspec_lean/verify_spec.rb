# frozen_string_literal: true

require_relative "../support/calculator"

RSpec.describe RSpecLean, ".verify default verifier" do
  around do |example|
    previous = described_class.configuration.verifier
    example.run
  ensure
    described_class.configuration.verifier = previous
  end

  it "uses the Lean pipeline, which reports source it cannot verify as unsupported with its location" do
    spec = RSpecLean::Dsl::Specification.build(
      target: Calculator, method_name: :increment, parameters: { a: Integer },
      body: ->(a) { a + 1 }, syntax: :rspec, location: [__FILE__, __LINE__]
    )
    described_class.reset_configuration!
    result = described_class.verify(spec)

    expect(result).to be_unsupported
    expect(result).not_to be_passed
    # The location names no proof declaration, so the parser rejects it.
    expect(result.reason).to include("Missing proof block")
    expect(result.location).to match([__FILE__, Integer])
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
    spec = RSpecLean::Dsl::Specification.build(
      target: Calculator, method_name: :increment, parameters: { a: Integer },
      body: ->(a) { a + 1 }, syntax: :rspec, location: [__FILE__, __LINE__]
    )
    described_class.configuration.verifier = lambda do |received|
      RSpecLean::Result.proved(message: received.method_name.to_s)
    end
    result = described_class.verify(spec)

    expect(result).to be_proved
    expect(result.message).to eq("increment")
  end
end

RSpec.describe RSpecLean, ".verify with modified core methods" do
  around do |example|
    previous = described_class.configuration.verifier
    example.run
  ensure
    described_class.configuration.verifier = previous
  end

  it "applies the core method check only to the Lean verifier" do
    spec = RSpecLean::Specification.new(Calculator, :increment, { a: Integer }, proc {}, :rspec, [__FILE__, __LINE__])
    config = described_class.configuration
    allow(RSpecLean::Analyzer::CoreMethods).to receive(:intact?).and_return(false)
    config.verifier = config.method(:verify_with_lean)
    result = described_class.verify(spec)
    expect(result).to be_unsupported
    expect(result.location).to eq(spec.location)

    config.verifier = ->(_received) { RSpecLean::Result.proved }
    expect(described_class.verify(spec)).to be_proved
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
    spec = RSpecLean::Dsl::Specification.build(
      target: Calculator, method_name: :increment, parameters: { a: Integer },
      body: ->(a) { a + 1 }, syntax: :rspec, location: [__FILE__, __LINE__]
    )
    described_class.configuration.verifier = ->(_received) { :not_a_result }

    expect { described_class.verify(:not_a_spec) }.to raise_error(RSpecLean::SpecificationError)
    expect { described_class.verify(spec) }.to raise_error(RSpecLean::VerificationError)
  end
end
