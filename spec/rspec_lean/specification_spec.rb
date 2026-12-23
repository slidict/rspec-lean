# frozen_string_literal: true

require_relative "../support/calculator"

RSpec.describe RSpecLean::Specification do
  subject(:spec) { described_class.new(**attributes) }

  let(:attributes) do
    { target: Calculator, method_name: :add, parameters: { a: Integer, b: Integer },
      body: proc { |a, b| a + b }, syntax: :rspec, location: [__FILE__, __LINE__] }
  end

  it "takes an immutable snapshot" do
    expect(spec).to be_frozen
    attributes[:parameters].clear
    attributes[:location].clear
    expect(spec.parameters.keys).to eq(%i[a b])
    expect(spec.parameters).to be_frozen
    expect(spec.location.first).to eq(__FILE__)
    expect(spec.location).to be_frozen
  end

  it "compares block identity, ordered parameters, syntax, kind and call site" do
    copy = described_class.new(**attributes)
    expect(copy).to eql(spec)
    expect(copy.hash).to eq(spec.hash)
    expect(spec.with(body: spec.body.dup)).not_to eq(spec)
    expect(spec.with(parameters: { b: Integer, a: Integer })).not_to eq(spec)
    expect(spec.with(syntax: :minitest)).not_to eq(spec)
    expect(spec.with(kind: :singleton)).not_to eq(spec)
    expect(spec.with(location: [__FILE__, 1])).not_to eq(spec)
  end
end

RSpec.describe RSpecLean::Specification, "method kinds" do
  let(:spec) do
    described_class.new(target: Calculator, method_name: :add, parameters: { a: Integer, b: Integer },
                        body: proc { |a, b| a + b }, syntax: :rspec, location: [__FILE__, __LINE__])
  end

  it "formats labels for instance and singleton methods and rejects unknown kinds" do
    singleton = spec.with(kind: :singleton)
    expect(spec).to be_instance
    expect(spec.label).to eq("Calculator#add")
    expect(singleton).to be_singleton
    expect(singleton.label).to eq("Calculator.add")
    expect { spec.with(kind: :other) }.to raise_error(RSpecLean::SpecificationError, /method kind/)
  end

  it "snapshots replacement parameters and location in with" do
    parameters = { x: Integer }
    file = +"other.rb"
    location = [file, 12]
    copy = spec.with(parameters:, location:)
    parameters.clear
    file.replace("mutated.rb")
    location.clear
    expect(copy.parameters).to eq(x: Integer).and be_frozen
    expect(copy.location).to eq(["other.rb", 12]).and be_frozen
    expect(copy.location.first).to be_frozen
  end
end
