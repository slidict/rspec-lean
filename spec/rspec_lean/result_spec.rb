# frozen_string_literal: true

RSpec.describe RSpecLean::Result do
  it "supports all five statuses and treats only proved as a pass" do
    proved = described_class.proved
    unproved = described_class.unproved
    counterexample = described_class.counterexample(a: -1, b: 0)
    unsupported = described_class.unsupported("Float is not supported")
    error = described_class.error("boom")

    expect(proved).to be_proved
    expect(proved).to be_passed
    expect([unproved, counterexample, unsupported, error].none?(&:passed?)).to be(true)
    expect(counterexample).to be_counterexample
    expect(counterexample.counterexample).to eq(a: -1, b: 0)
    expect(unsupported.reason).to eq("Float is not supported")
    expect(error.message).to eq("boom")
  end

  it "is immutable and rejects unknown statuses" do
    result = described_class.counterexample(a: 1)

    expect(result).to be_frozen
    expect(result.counterexample).to be_frozen
    expect { described_class.new(status: :unknown) }.to raise_error(ArgumentError)
  end
end

RSpec.describe RSpecLean::Result, "details" do
  it "keeps the location of unsupported source and the reason for an error" do
    unsupported = described_class.unsupported("unsupported if_node", location: ["calc.rb", 3, 5])
    error = described_class.error("Lean is not available", reason: :lean_unavailable)

    expect(unsupported.location).to eq(["calc.rb", 3, 5])
    expect(unsupported.location).to be_frozen
    expect([error.status, error.reason]).to eq(%i[error lean_unavailable])
  end

  it "shows the location in the unsupported failure message" do
    spec = Struct.new(:target, :method_name).new("Calculator", :distance)
    result = described_class.unsupported("unsupported if_node", location: ["calc.rb", 3, 5])
    expect(RSpecLean::FailureFormatter.format(spec, result))
      .to eq("Verification unsupported for Calculator#distance: unsupported if_node; at calc.rb:3:5")
  end
end

RSpec.describe RSpecLean::Result, "counterexample arguments" do
  it "preserves an input named location in the keyword form" do
    result = described_class.counterexample(location: 4)
    expect(result.counterexample).to eq(location: 4)
    located = described_class.counterexample({ location: 4 }, location: ["calc.rb", 5])
    expect(RSpecLean::FailureFormatter.counterexample_detail(located)).to eq("location=4; at calc.rb:5")
    expect(RSpecLean::FailureFormatter.counterexample_detail(result)).to eq("location=4")
  end
end
