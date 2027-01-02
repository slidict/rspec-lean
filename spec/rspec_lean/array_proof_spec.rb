# frozen_string_literal: true

# A table of claims, one example each, so the group is long.
# rubocop:disable Metrics/BlockLength

require "spec_helper"
require_relative "../support/lean_toolchain"
require_relative "../support/sample_lists"

# Proofs about arrays of Integers checked by Lean. Each claim covers the empty
# array, out-of-range indexes, duplicates or order, and each wrong claim must
# not prove. Finite sampling is never used.
RSpec.describe RSpecLean::Verifier, "array proofs", :lean do
  include LeanToolchain::Helpers
  include ArrayProofs

  before { require_lean! }

  def status(name, body, syntax = :rspec)
    with_specification(name, body, syntax:) do |spec|
      described_class.new(prover: RSpecLean::Prover::Runner.new(timeout: 60)).call(spec)
    end
  end

  def self.proves(title, name, body)
    it("proves #{title}") do
      result = status(name, body)
      expect(result.status).to eq(:proved), result.inspect
    end
  end

  def self.refuses(title, name, body, as: :counterexample)
    it("does not prove #{title}") do
      result = status(name, body)
      expect(result.status).to eq(as), result.inspect
    end
  end

  describe "map" do
    proves "that the length is kept", :doubled, "expect(subject.doubled(xs).length).to eq(xs.length)"
    proves "the sum of doubled elements", :doubled, "expect(subject.doubled(xs).sum).to eq(xs.sum * 2)"
    proves "an empty array maps to an empty array", :doubled, "expect(subject.doubled(xs)).to eq([]) if xs.empty?"
    proves "an outer variable inside the block", :shifted, "expect(subject.shifted(xs, offset).length).to eq(xs.size)"
    proves "adding zero as the identity", :shifted, "expect(subject.shifted(xs, offset)).to eq(xs) if offset == 0"
    proves "a nested block over another array", :nested, "expect(subject.nested(xs, ys).length).to eq(xs.length)"
    refuses "a wrong factor", :doubled, "expect(subject.doubled(xs).sum).to eq(xs.sum * 3)"
    refuses "an equality that fails for any nonempty array", :doubled, "expect(subject.doubled(xs)).to eq(xs)"
  end

  describe "select, reject and count" do
    proves "that filtering never lengthens", :positives, "expect(subject.positives(xs).length).to be <= xs.length"
    proves "that every kept element passes", :positives, "expect(subject.positives(xs).all? { |x| x > 0 }).to eq(true)"
    proves "that filter is idempotent", :positives,
           "expect(subject.positives(subject.positives(xs))).to eq(subject.positives(xs))"
    proves "filter as an alias of select", :filtered, "expect(subject.filtered(xs)).to eq(xs.select { |x| x > 0 })"
    proves "select and reject partition the array", :non_positives,
           "expect(subject.non_positives(xs).length + xs.select { |x| x > 0 }.length).to eq(xs.length)"
    proves "count equals the length of the selection", :positive_count,
           "expect(subject.positive_count(xs)).to eq(xs.select { |x| x > 0 }.length)"
    proves "that duplicates are counted twice", :positive_count,
           "expect(subject.positive_count(xs + xs)).to eq(subject.positive_count(xs) * 2)"
    refuses "a strict length bound", :positives, "expect(subject.positives(xs).length).to be < xs.length"
    refuses "a count that ignores duplicates", :positive_count,
            "expect(subject.positive_count(xs + xs)).to eq(subject.positive_count(xs))"
    refuses "the complement of a selection", :non_positives, "expect(subject.non_positives(xs).length).to eq(xs.length)"
  end

  describe "any? and all?" do
    proves "that no element satisfies any? on an empty array", :any_negative,
           "expect(!subject.any_negative(xs)).to eq(true) if xs.empty?"
    proves "that every element satisfies all? on an empty array", :all_negative,
           "expect(subject.all_negative(xs)).to eq(true) if xs.empty?"
    proves "all? of a concatenation", :all_negative,
           "expect(subject.all_negative(xs + [-1])).to eq(true) if xs.all? { |x| x < 0 }"
    refuses "any? capturing the outer integer in the receiver", :literal,
            "expect([num].any? { |num| num == 0 }).to eq(true)"
    refuses "all? capturing the outer integer in the receiver", :literal,
            "expect(![num].all? { |num| num == 0 }).to eq(true)"
    proves "a quantifier shadowing an array parameter", :doubled,
           "expect(xs.all? { |xs| xs == xs }).to eq(true)"
    refuses "any? for every array", :any_negative, "expect(subject.any_negative(xs)).to eq(true)"
    refuses "all? that fails an empty array", :all_negative, "expect(!subject.all_negative(xs)).to eq(true)"
  end

  describe "length, sum, empty? and reverse" do
    proves "size and length agree", :sizes, "expect(subject.sizes(xs)).to eq(xs.length * 2)"
    proves "that the sum of nothing is zero", :total, "expect(subject.total(xs)).to eq(0) if xs.empty?"
    proves "reverse twice", :backwards, "expect(subject.backwards(subject.backwards(xs))).to eq(xs)"
    proves "that reverse keeps the sum", :backwards, "expect(subject.backwards(xs).sum).to eq(xs.sum)"
    proves "an empty array is its own reverse", :backwards, "expect(subject.backwards(xs)).to eq(xs) if xs.empty?"
    proves "empty? exactly when the length is zero", :blank, "expect(subject.blank(xs)).to eq(true) if xs.length == 0"
    refuses "reverse as the identity", :backwards, "expect(subject.backwards(xs)).to eq(xs)"
    refuses "a sum that ignores the elements", :total, "expect(subject.total(xs)).to eq(xs.length)"
    refuses "empty? for every array", :blank, "expect(subject.blank(xs)).to eq(true)"
  end

  describe "concatenation and equality" do
    proves "the length of a concatenation", :joined,
           "expect(subject.joined(xs, ys).length).to eq(xs.length + ys.length)"
    proves "the sum of a concatenation", :joined, "expect(subject.joined(xs, ys).sum).to eq(xs.sum + ys.sum)"
    proves "an empty array as the right identity", :joined, "expect(subject.joined(xs, ys)).to eq(xs) if ys.empty?"
    proves "an empty array as the left identity", :joined, "expect(subject.joined(xs, ys)).to eq(ys) if xs.empty?"
    proves "that equal arrays compare equal", :same, "expect(subject.same(xs, ys)).to eq(true) if xs == ys"
    refuses "that concatenation commutes", :joined, "expect(subject.joined(xs, ys)).to eq(subject.joined(ys, xs))"
    refuses "that unequal lengths cannot differ", :same,
            "expect(subject.same(xs, ys)).to eq(true) if xs.length == ys.length"
  end

  describe "fetch with a default" do
    proves "the default past the end", :at,
           "expect(subject.at(xs, index)).to eq(0) if index >= xs.length && index <= 100"
    proves "the default before the start", :at,
           "expect(subject.at(xs, index)).to eq(0) if index < -xs.length && index >= -100"
    proves "the default for bounded indexes of an empty array", :at,
           "expect(subject.at(xs, index)).to eq(0) if xs.empty? && index >= -100 && index <= 100"
    refuses "an unrestricted index even on an empty array", :at, "expect(subject.at([], index)).to eq(0)",
            as: :unproved
    refuses "an overflowing index in a proof block", :at,
            "expect([].fetch(#{RbConfig::LIMITS.fetch('LONG_MAX') + 1}, 0)).to eq(0)", as: :unproved
    refuses "an underflowing index in a call", :at,
            "expect(subject.at([], #{RbConfig::LIMITS.fetch('LONG_MIN') - 1})).to eq(0)", as: :unproved
    refuses "an overflowing index in a condition with an empty branch", :at,
            "if [].fetch(#{RbConfig::LIMITS.fetch('LONG_MAX') + 1}, 0) > 0\nend\n" \
            "expect(subject.at(xs, 0)).to eq(subject.at(xs, 0))", as: :unproved
    refuses "an overflowing index in an elsif condition", :at,
            "if xs.empty?\nelsif [].fetch(#{RbConfig::LIMITS.fetch('LONG_MIN') - 1}, 0) > 0\nend\n" \
            "expect(subject.at(xs, 0)).to eq(subject.at(xs, 0))", as: :unproved
    proves "a condition whose index an outer condition bounds", :at,
           "if index >= -100 && index <= 100\nif [].fetch(index, 0) > 0\nend\nend\n" \
           "expect(subject.at(xs, 0)).to eq(subject.at(xs, 0))"
    refuses "overflow in a map even when only its length matters", :at,
            "expect(xs.map { |i| subject.at([], i) }.length).to eq(xs.length)", as: :unproved
    proves "the first element for index 0", :at, "expect(subject.at([7] + xs, 0)).to eq(7)"
    proves "the last of a single element by -1", :at, "expect(subject.at([7], -1)).to eq(7)"
    proves "the first of two elements by -2", :at, "expect(subject.at([7, 8], -2)).to eq(7)"
    refuses "the default for every small nonnegative index", :at,
            "expect(subject.at(xs, index)).to eq(0) if index >= 0 && index <= 100"
    refuses "the default for every small negative index", :at,
            "expect(subject.at(xs, index)).to eq(0) if index < 0 && index >= -100"
    refuses "a default for the last valid index", :at,
            "expect(subject.at(xs, index)).to eq(0) if index == xs.length - 1 && index <= 100"
  end

  describe "include? and literals" do
    proves "membership after appending", :contains, "expect(subject.contains(xs + [value], value)).to eq(true)"
    proves "that nothing is in an empty array", :contains,
           "expect(!subject.contains(xs, value)).to eq(true) if xs.empty?"
    proves "membership in a repeated element", :contains, "expect(subject.contains([value, value], value)).to eq(true)"
    refuses "membership for every array", :contains, "expect(subject.contains(xs, value)).to eq(true)"
    proves "the length of a literal built from an Integer parameter", :literal,
           "expect(subject.literal(num).length).to eq(3)"
    proves "the sum of a literal built from an Integer parameter", :literal,
           "expect(subject.literal(num).sum).to eq(num * 2 + 2)"
    refuses "a wrong length of a literal", :literal, "expect(subject.literal(num).length).to eq(4)"
  end

  describe "guards and preconditions" do
    refuses "a claim under an unsatisfiable guard", :doubled,
            "expect(subject.doubled(xs).length).to eq(0) if xs.length < 0", as: :unproved
    proves "a guard on the length", :doubled, "expect(subject.doubled(xs).length).to be >= 2 if xs.length >= 2"
  end

  it "proves array claims through the Minitest syntax too" do
    result = status(:doubled, "assert_equal(xs.length, SampleLists.new.doubled(xs).length)", :minitest)
    expect(result.status).to eq(:proved), result.inspect
    result = status(:doubled, "assert_equal(xs.sum * 3, SampleLists.new.doubled(xs).sum)", :minitest)
    expect(result.status).to eq(:counterexample), result.inspect
  end

  it "checks both signed long limits and refuses overflow through Minitest" do
    lower, upper = RbConfig::LIMITS.values_at("LONG_MIN", "LONG_MAX")
    [lower, upper].each do |index|
      expect([].fetch(index, 0)).to eq(0)
      body = "assert_equal(0, SampleLists.new.at([], #{index}))"
      expect(status(:at, body, :minitest).status).to eq(:proved)
    end
    expect { [].fetch(upper + 1, 0) }.to raise_error(RangeError)
    body = "assert_equal(0, SampleLists.new.at([], #{upper} + 1))"
    expect(status(:at, body, :minitest).status).to eq(:unproved)
  end

  # Finite agreement is evidence, not a proof of semantic preservation: it checks
  # that the Lean text the prover builds computes what Ruby computes on these inputs.
  describe "agreement with Ruby on concrete inputs" do
    let(:arrays) { [[], [0], [2, 2], [-3, 0, 3, 3]] }
    let(:indexes) { [-5, -4, -3, -1, 0, 2, 3, 4] }
    let(:ruby) { SampleLists.new }

    def literal(value) = value.inspect

    def expectation(name, args)
      result = ruby.public_send(name, *args)
      call = "subject.#{name}(#{args.map { |arg| literal(arg) }.join(', ')})"
      return "expect(#{call}).to eq(#{literal(result)})" unless [true, false].include?(result)

      result ? "expect(#{call}).to eq(true)" : "expect(!#{call}).to eq(true)"
    end

    def agrees?(name, inputs)
      body = inputs.map { |args| expectation(name, args) }.join("\n")
      result = status(name, body)
      expect(result.status).to eq(:proved), "#{name}: #{result.inspect}"
    end

    it "computes the same results as Ruby for one-array methods" do
      %i[doubled positives filtered non_positives positive_count any_negative all_negative total sizes blank
         backwards].each { |name| agrees?(name, arrays.map { |array| [array] }) }
    end

    it "computes the same results as Ruby for two-array methods and fetch" do
      agrees?(:joined, arrays.product(arrays))
      agrees?(:same, arrays.product(arrays))
      agrees?(:at, arrays.product(indexes))
      agrees?(:contains, arrays.product([0, 2, 3, -3, 9]))
      agrees?(:shifted, arrays.product([-1, 0, 4]))
    end

    it "rejects an expected value that Ruby does not compute" do
      body = "expect(subject.at([1, 2, 3], -4)).to eq(1)"
      expect(status(:at, body).status).to eq(:counterexample)
      expect(status(:backwards, "expect(subject.backwards([1, 2])).to eq([1, 2])").status).to eq(:counterexample)
    end
  end
end
# rubocop:enable Metrics/BlockLength
