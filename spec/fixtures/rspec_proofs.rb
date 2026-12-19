# frozen_string_literal: true

require "rspec/lean"

RSpec.describe Calculator do
  prove :add, a: Integer, b: Integer do |a, b|
    expect(subject.add(a, b)).to eq(a + b)
  end

  prove :increment, a: Integer do |a|
    expect(subject.increment(a)).to eq(a + 1)
  end

  prove :max, a: Integer, b: Integer do |a, b|
    result = subject.max(a, b)
    expect(result).to be >= a
    expect(result).to be >= b
    expect(result == a || result == b).to eq(true)
  end

  prove :absolute, a: Integer do |a|
    expect(subject.absolute(a)).to eq(a) if a >= 0
  end

  prove :distance, a: Integer, b: Integer do |a, b|
    expect(subject.distance(a, b)).to eq((a - b).abs)
  end
end
