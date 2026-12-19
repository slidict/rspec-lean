# frozen_string_literal: true

require "rspec/lean"
require_relative "../calculator"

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
    result = subject.absolute(a)
    expect(result).to be >= 0
    expect(result == a || result == -a).to eq(true)
  end

  prove :distance, a: Integer, b: Integer do |a, b|
    expect(subject.distance(a, b)).to eq((a - b).abs)
  end
end
