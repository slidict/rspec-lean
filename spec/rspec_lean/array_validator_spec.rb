# frozen_string_literal: true

# One example per construct keeps the table readable, so the group is long.
# rubocop:disable Metrics/BlockLength

require "spec_helper"
require_relative "../support/sample_lists"

RSpec.describe RSpecLean::Analyzer::Validator, "arrays" do
  include ArrayProofs

  let(:ir) { RSpecLean::IR }

  it "gives the target and its claim the types of the declaration" do
    theorem = proof(:doubled, "expect(subject.doubled(xs)).to eq(xs.map { |x| x * 2 })")
    expect(theorem.parameters.map(&:type)).to eq([:integer_array])
    expect(theorem.target.body).to be_a(ir::Iteration).and have_attributes(name: :map, type: :integer_array)
    expect(theorem.obligations.first.claim).to have_attributes(operator: :==, type: :boolean)
  end

  it "reads the same claims from RSpec and Minitest" do
    rspec = proof(:backwards, "expect(subject.backwards(xs).length).to eq(xs.size)")
    minitest = proof(:backwards, "assert_equal(xs.size, SampleLists.new.backwards(xs).length)", :minitest)
    expect(minitest).to eq(rspec)
    xs = ir::Variable.new(:xs, :integer_array)
    call = ir::Call.new(:backwards, [xs], :integer_array)
    expect(rspec.obligations.first.claim).to eq(ir::Binary.new(:==, ir::Unary.new(:length, call),
                                                               ir::Unary.new(:length, xs)))
  end

  it "translates every supported iteration and array method" do
    { positives: :select, filtered: :select, non_positives: :reject, positive_count: :count,
      any_negative: :any?, all_negative: :all?, doubled: :map }.each do |name, operation|
      claim = %i[any_negative all_negative].include?(name) ? "eq(true)" : "eq(subject.#{name}(xs))"
      theorem = proof(name, "expect(subject.#{name}(xs)).to #{claim}")
      expect(theorem.target.body).to be_a(ir::Iteration).and have_attributes(name: operation)
    end
    { total: :sum, blank: :empty?, backwards: :reverse }.each do |name, operator|
      claim = name == :blank ? "eq(true)" : "eq(subject.#{name}(xs))"
      theorem = proof(name, "expect(subject.#{name}(xs)).to #{claim}")
      expect(theorem.target.body).to have_attributes(class: ir::Unary, operator:)
    end
    expect(proof(:sizes, "expect(subject.sizes(xs)).to eq(0)").target.body.left.operator).to eq(:length)
    expect(proof(:joined, "expect(subject.joined(xs, ys)).to eq(xs)").target.body)
      .to have_attributes(class: ir::Binary, operator: :+, type: :integer_array)
    expect(proof(:same, "expect(subject.same(xs, ys)).to eq(true)").target.body.type).to eq(:boolean)
    expect(proof(:at, "expect(subject.at(xs, index)).to eq(0)").target.body)
      .to have_attributes(class: ir::Send, name: :fetch)
    expect(proof(:contains, "expect(subject.contains(xs, value)).to eq(true)").target.body)
      .to have_attributes(class: ir::Send, name: :include?)
    literal = proof(:literal, "expect(subject.literal(num).length).to eq(3)", types: { num: Integer })
    expect(literal.target.body).to be_a(ir::ArrayLiteral).and have_attributes(type: :integer_array)
  end

  it "keeps the block parameter local and sees outer locals from inside blocks" do
    shifted = proof(:shifted, "expect(subject.shifted(xs, offset).length).to eq(xs.length)").target.body
    expect(shifted.body.right).to eq(ir::Variable.new(:offset, :integer, nil))
    nested = proof(:nested, "expect(subject.nested(xs, ys).length).to eq(xs.length)").target.body
    expect(nested.body).to be_a(ir::Iteration).and have_attributes(parameter: :y)
    expect(nested.body.body.left).to eq(ir::Variable.new(:y, :integer, nil))
    squares = proof(:squared_sum, "expect(subject.squared_sum(xs)).to be >= 0").target.body
    expect(squares).to be_a(ir::Let).and have_attributes(name: :squares)
    expect(proof(:shadowed, "expect(subject.shadowed(xs, x).length).to eq(xs.length)",
                 types: { xs: ArrayProofs::ARRAY, x: Integer }).target.body.body.left)
      .to eq(ir::Variable.new(:x, :integer, nil))
  end

  it "reads array operations and blocks in proof blocks" do
    theorem = proof(:positives, <<~SPEC)
      kept = subject.positives(xs)
      expect(kept.count { |x| x > 0 }).to eq(kept.length)
      expect(kept.all? { |x| x > 0 }).to eq(true)
      expect(xs.reject { |x| x > 0 }.length + kept.size).to eq(xs.length)
      expect(subject.positives(xs + [1])).to eq(subject.positives(xs.reverse).reverse + [1]) if xs.include?(1)
      expect(xs.fetch(-1, 0)).to eq(0) if xs.empty?
    SPEC
    expect(theorem.bindings.map(&:name)).to eq([:kept])
    expect(theorem.obligations.size).to eq(5)
  end

  it "rejects what it cannot prove, with a location" do
    %i[first_element destructive each_element numbered implicit symbol_proc two_parameters statements splat
       minimum negative_sum].each do |name|
      expect { proof(name, "expect(subject.#{name}(xs)).to eq(xs)") }
        .to raise_error(RSpecLean::SpecificationError, /sample_lists.rb:\d+:/), name.to_s
    end
  end

  it "rejects unsupported array syntax in proof blocks" do
    ["expect(xs.each { |x| x }).to eq(xs)", "expect(xs.map(&:abs)).to eq(xs)", "expect(xs.map { _1 }).to eq(xs)",
     "expect(xs.map { |x, y| x }).to eq(xs)", "expect(xs.map { |x| y = x; y }).to eq(xs)", "expect(xs[0]).to eq(1)",
     "expect(xs.min).to eq(1)", "expect(xs.first).to eq(1)", "expect(xs.sum { |x| x }).to eq(1)",
     "expect(xs.count(1)).to eq(1)", "expect(xs.map! { |x| x }).to eq(xs)", "expect([*xs]).to eq(xs)",
     "expect(xs.map { |x| x }).to be >= xs", "expect(xs.length).to eq(xs)", "expect(xs.sum).to eq(true)",
     "expect(xs + 1).to eq(xs)", "expect(xs.map { |x| x > 0 }).to eq(xs)", "expect(xs.select { |x| x }).to eq(xs)",
     "expect(1.length).to eq(1)", "expect(xs.map { |x| x }.sum { }).to eq(1)",
     "expect(xs.fetch(0)).to eq(1)"].each do |body|
      expect { proof(:doubled, body) }.to raise_error(RSpecLean::SpecificationError, /:\d+/), body
    end
  end

  it "does not let a block parameter capture a renamed local" do
    capture = "xs = subject.doubled(xs)\nexpect(xs.map { |binding_0| binding_0 + xs.length }.length).to eq(xs.length)"
    expect { proof(:doubled, capture) }.to raise_error(RSpecLean::SpecificationError, /unsupported block/)
    other = capture.sub("|binding_0| binding_0", "|y| y")
    expect(proof(:doubled, other).bindings.size).to eq(1)
  end

  it "rejects other element types and unresolved declarations" do
    expect { proof(:doubled, "expect(xs.length).to eq(1)", types: { xs: [String] }) }
      .to raise_error(RSpecLean::SpecificationError)
    expect do
      validate("prove :doubled, xs: [Integer, Integer] do |xs|\nexpect(xs.length).to eq(1)\nend",
               :doubled, { xs: ArrayProofs::ARRAY }, :rspec)
    end
      .to raise_error(RSpecLean::SpecificationError)
    expect do
      validate("prove :doubled, xs: [Missing] do |xs|\nexpect(xs.length).to eq(1)\nend",
               :doubled, { xs: ArrayProofs::ARRAY }, :rspec)
    end
      .to raise_error(RSpecLean::SpecificationError)
  end

  it "compares the array shape in the source with the recorded declaration" do
    scalar = "prove(:doubled, xs: Integer) { |xs| expect(subject.doubled(xs).length).to eq(xs.length) }"
    array = "assert_proof(SampleLists, :literal, num: [Integer]) { |num| assert_equal(3, [num].length) }"
    expect { validate(scalar, :doubled, { xs: [Integer] }, :rspec) }.to raise_error(RSpecLean::SpecificationError)
    expect { validate(array, :literal, { num: Integer }, :minitest) }.to raise_error(RSpecLean::SpecificationError)
  end

  it "reports the declared type of a mismatching signature" do
    expect { proof(:doubled, "expect(xs).to eq(xs)", types: { xs: Integer }) }
      .to raise_error(RSpecLean::SpecificationError)
  end
end
# rubocop:enable Metrics/BlockLength
