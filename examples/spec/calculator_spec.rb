# frozen_string_literal: true

require "rspec"
require_relative "../calculator"

RSpec.describe Calculator do
  subject(:calculator) { described_class.new }

  describe "#add" do
    it { expect(calculator.add(2, 3)).to eq(5) }
    it { expect(calculator.add(-2, -3)).to eq(-5) }
    it { expect(calculator.add(-2, 3)).to eq(1) }
    it { expect(calculator.add(2, -3)).to eq(-1) }
    it { expect(calculator.add(0, 0)).to eq(0) }
    it { expect(calculator.add(5, 0)).to eq(5) }
    it { expect(calculator.add(0, 5)).to eq(5) }
  end

  describe "#increment" do
    it { expect(calculator.increment(1)).to eq(2) }
    it { expect(calculator.increment(0)).to eq(1) }
    it { expect(calculator.increment(-1)).to eq(0) }
    it { expect(calculator.increment(-5)).to eq(-4) }
  end

  describe "#max" do
    it { expect(calculator.max(3, 5)).to eq(5) }
    it { expect(calculator.max(5, 3)).to eq(5) }
    it { expect(calculator.max(3, 3)).to eq(3) }
    it { expect(calculator.max(-3, -5)).to eq(-3) }
    it { expect(calculator.max(-5, -3)).to eq(-3) }
    it { expect(calculator.max(-3, 5)).to eq(5) }
    it { expect(calculator.max(3, -5)).to eq(3) }
    it { expect(calculator.max(0, 0)).to eq(0) }
  end

  describe "#distance" do
    it { expect(calculator.distance(-10, -10)).to eq(0) }
    it { expect(calculator.distance(-10, -1)).to eq(9) }
    it { expect(calculator.distance(-10, 0)).to eq(10) }
    it { expect(calculator.distance(-10, 10)).to eq(20) }
    it { expect(calculator.distance(-1, -10)).to eq(9) }
    it { expect(calculator.distance(-1, -1)).to eq(0) }
    it { expect(calculator.distance(-1, 0)).to eq(1) }
    it { expect(calculator.distance(-1, 10)).to eq(11) }
    it { expect(calculator.distance(0, -10)).to eq(10) }
    it { expect(calculator.distance(0, -1)).to eq(1) }
    it { expect(calculator.distance(0, 0)).to eq(0) }
    it { expect(calculator.distance(0, 10)).to eq(10) }
    it { expect(calculator.distance(10, -10)).to eq(20) }
    it { expect(calculator.distance(10, -1)).to eq(11) }
    it { expect(calculator.distance(10, 0)).to eq(10) }
    it { expect(calculator.distance(10, 10)).to eq(0) }
  end

  describe "#absolute" do
    it { expect(calculator.absolute(5)).to eq(5) }
    it { expect(calculator.absolute(-5)).to eq(5) }
    it { expect(calculator.absolute(0)).to eq(0) }
    it { expect(calculator.absolute(-1)).to eq(1) }
    it { expect(calculator.absolute(1)).to eq(1) }
  end
end
