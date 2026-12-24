# frozen_string_literal: true

# Run in a separate process with RSpec only. Proof examples sit next to
# ordinary ones.
require "rspec/lean"
require_relative "calculators"

RSpecLean.configuration.lean = ENV.fetch("INTEGRATION_LEAN") if ENV.key?("INTEGRATION_LEAN")

RSpec.describe IntegrationCalculator do
  prove :distance, a: Integer, b: Integer do |a, b|
    expect(subject.distance(a, b)).to eq((a - b).abs)
  end

  it "runs ordinary examples" do
    expect(IntegrationCalculator.new.distance(3, 5)).to eq(2)
  end

  it "does not load Minitest" do
    expect(defined?(Minitest)).to be_nil
  end
end

RSpec.describe OffByOneCalculator do
  prove :increment, a: Integer do |a|
    expect(subject.increment(a)).to eq(a + 1)
  end
end

RSpec.describe TrappedDistance do
  prove :distance, a: Integer, b: Integer do |a, b|
    expect(subject.distance(a, b)).to eq((a - b).abs)
  end
end

RSpec.describe EarlyReturnDistance do
  prove :distance, a: Integer, b: Integer do |a, b|
    expect(subject.distance(a, b)).to eq((a - b).abs)
  end
end

RSpec.describe Label do
  prove :format, text: String, enabled: RSpecLean::Boolean do |text, enabled|
    result = subject.format(text, enabled)
    if enabled
      expect(result).to eq(text == "" ? "" : "★" + text) # rubocop:disable Style/StringConcatenation
    else
      expect(result).to be_nil
    end
  end

  prove :visible, text: String, enabled: RSpecLean::Boolean do |text, enabled|
    expect(subject.visible(text, enabled)).to eq(enabled && text != "")
    expect(subject.visible("", enabled)).to be(false)
    expect(subject.visible(text, true)).to be(true) if text == "★"
  end

  prove :flag, enabled: RSpecLean::Boolean do |enabled|
    expect(subject.flag(enabled)).to be(nil)
  end
end

RSpec.describe ClassMethodCalculator do
  prove ".shift", base: Integer, delta: Integer do |base, delta|
    expect(described_class.shift(base, delta:)).to eq(base + delta)
  end

  prove ".difference", minuend: Integer, subtrahend: Integer do |minuend, subtrahend|
    expect(described_class.difference(subtrahend:, minuend:)).to eq(minuend - subtrahend)
  end
end

RSpec.describe ModuleFunctionCalculator do
  prove ".clamp_nonneg", value: Integer do |value|
    expect(described_class.clamp_nonneg(value:)).to be >= 0
    expect(described_class.clamp_nonneg(value:)).to eq(value) if value >= 0
  end
end

RSpec.describe WrongKeywordCalculator do
  prove ".difference", minuend: Integer, subtrahend: Integer do |minuend, subtrahend|
    expect(described_class.difference(minuend:, subtrahend:)).to eq(subtrahend - minuend)
  end
end

RSpec.describe IntegrationList do
  prove :doubled, xs: [Integer] do |xs|
    expect(subject.doubled(xs).length).to eq(xs.length)
    expect(subject.doubled(xs).sum).to eq(xs.sum * 2)
  end
end

RSpec.describe TripledList do
  prove :doubled, xs: [Integer] do |xs|
    expect(subject.doubled(xs).sum).to eq(xs.sum * 2)
  end
end

RSpec.describe EmptyTrapList do
  prove :total, xs: [Integer] do |xs|
    expect(subject.total(xs)).to eq(xs.sum)
  end
end

RSpec.describe DestructiveList do
  prove :doubled, xs: [Integer] do |xs|
    expect(subject.doubled(xs).length).to eq(xs.length)
  end
end
