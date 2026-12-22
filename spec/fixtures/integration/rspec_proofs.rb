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
