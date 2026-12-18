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

  it "compares block identity, ordered parameters, syntax and call site" do
    copy = described_class.new(**attributes)
    expect(copy).to eql(spec)
    expect(copy.hash).to eq(spec.hash)
    expect(spec.with(body: spec.body.dup)).not_to eq(spec)
    expect(spec.with(parameters: { b: Integer, a: Integer })).not_to eq(spec)
    expect(spec.with(syntax: :minitest)).not_to eq(spec)
    expect(spec.with(location: [__FILE__, 1])).not_to eq(spec)
  end
end
