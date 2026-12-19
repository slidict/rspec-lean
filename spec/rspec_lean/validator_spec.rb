# frozen_string_literal: true

require "spec_helper"
require "tempfile"

# Methods read by the validator as source.
class SampleCalculator
  def add(num, other) = num + other
  def increment(num) = num + 1
  def max(num, other) = num - other >= 0 ? num : other
  def absolute(num) = num < 0 ? -num : num

  def distance(num, other)
    if num >= other
      num - other
    else
      other - num
    end
  end

  def positive(num)
    result = num > 0
    result && !(num < 1 || num == 0)
  end

  def invalid(num) = (num > 0).abs
  def mixed(num) = num > 0 ? num : num == 0
  def effect(num) = puts(num)
  def dynamic(num) = send(:add, num, num)
end

# Build declarations without evaluating their source.
module ProofExamples
  def proof(name, body, syntax = :rspec, type: Integer, klass: SampleCalculator)
    names = SampleCalculator.instance_method(name).parameters.map(&:last)
    params = names.to_h { |key| [key, type] }
    prefix = syntax == :rspec ? "prove" : "assert_proof #{klass.name},"
    args = names.map { |key| "#{key}: Integer" }.join(", ")
    text = "#{prefix} :#{name}, #{args} do |#{names.join(', ')}|\n#{body}\nend"
    validate(text, name, params, syntax)
  end

  def validate(text, name, params, syntax, klass = SampleCalculator)
    Tempfile.create do |file|
      file.write(text)
      file.flush
      spec = RSpecLean::Specification.new(klass, name, params, proc { raise }, syntax, [file.path, 1])
      described_class.new.validate(spec)
    end
  end

  def equivalent(name, rspec, minitest)
    theorem = proof(name, rspec)
    expect(theorem).to eq(proof(name, minitest, :minitest))
    theorem
  end
end

RSpec.describe RSpecLean::Analyzer::Validator do
  include ProofExamples

  it "translates arithmetic, conditionals and integer abs" do
    { add: ["num, other", "num + other"], increment: ["num", "num + 1"],
      distance: ["num, other", "(num - other).abs"] }.each do |name, pair|
      args, expected = pair
      theorem = equivalent(name, "expect(subject.#{name}(#{args})).to eq(#{expected})",
                           "assert_equal(#{expected}, SampleCalculator.new.#{name}(#{args}))")
      expect(theorem.target.body.type).to eq(:integer)
      expect(theorem.obligations.first.claim.operator).to eq(:==)
    end
  end
end

RSpec.describe RSpecLean::Analyzer::Validator do
  include ProofExamples

  it "preserves independent comparisons and truth claims" do
    theorem = equivalent(:max, <<~SPEC, <<~TEST)
      result = described_class.new.max(num, other)
      expect(result).to be >= num
      expect(result).to be >= other
      expect(result == num || result == other).to eq(true)
    SPEC
      result = SampleCalculator.new.max(num, other)
      assert_operator(result, :>=, num)
      assert_operator(result, :>=, other)
      assert(result == num || result == other)
    TEST
    expect(theorem.obligations.map { |item| item.claim.operator }).to eq(%i[>= >= ||])
  end

  it "retains the precondition without claiming negative inputs" do
    theorem = equivalent(:absolute, "expect(subject.absolute(num)).to eq(num) if num >= 0",
                         "assert_equal(num, SampleCalculator.new.absolute(num)) if num >= 0")
    expect(theorem.obligations.size).to eq(1)
    expect(theorem.obligations.first.guard.operator).to eq(:>=)
  end
end

RSpec.describe RSpecLean::Analyzer::Validator do
  include ProofExamples

  it "negates all earlier branches for elsif and else" do
    theorem = proof(:absolute, <<~SPEC)
      if num > 0
        expect(subject.absolute(num)).to eq(num)
      elsif num == 0
        expect(subject.absolute(num)).to eq(0)
      else
        x = -num
        expect(subject.absolute(num)).to eq(x)
      end
    SPEC
    first, second, last = theorem.obligations.map(&:guard)
    expect(second.left.operator).to eq(:!)
    expect(second.left.argument).to eq(first)
    expect(last.operator).to eq(:"&&")
    expect(last.left).to eq(second.left)
    expect(last.right.argument).to eq(second.right)
  end
end

RSpec.describe RSpecLean::Analyzer::Validator do
  include ProofExamples

  it "checks local bindings and boolean returns" do
    theorem = equivalent(:positive, "expect(subject.positive(num)).to eq(true)",
                         "assert(SampleCalculator.new.positive(num))")
    expect(theorem.target.body).to be_a(RSpecLean::IR::Let)
    expect(theorem.target.body.type).to eq(:boolean)
  end

  it "rejects invalid implementations at the method source" do
    %i[invalid mixed effect dynamic].each do |name|
      expect { proof(name, "expect(subject.#{name}(num)).to eq(num)") }
        .to raise_error(RSpecLean::SpecificationError, /validator_spec.rb:\d+:/)
    end
  end
end

RSpec.describe RSpecLean::Analyzer::Validator do
  include ProofExamples

  it "checks the declared class and types" do
    expect { proof(:increment, "assert_equal(num, num)", :minitest, klass: String) }
      .to raise_error(RSpecLean::SpecificationError, /:1:/)
    expect { proof(:increment, "expect(num).to eq(num)", type: String) }
      .to raise_error(RSpecLean::SpecificationError, /:\d+:/)
  end

  it "rejects missing, ambiguous, impure and mistyped assertions with a location" do
    ["", "x = num", "assert(num)", "expect(num).to match(num)", "expect(increment(num)).to eq(num)",
     "expect(other.increment(num)).to eq(num)", "expect(subject.increment(num > 0)).to eq(num)",
     "expect(missing).to eq(num)", "expect((num > 0).abs).to eq(num)", "expect(num).to eq(true)",
     "expect(num).to eq(num) if num", "expect(num).to eq(num)\nputs(num)"].each do |body|
      expect { proof(:increment, body) }.to raise_error(RSpecLean::SpecificationError, /:\d+:/)
    end
  end
end

RSpec.describe RSpecLean::Analyzer::Validator do
  include ProofExamples

  it "checks generated arithmetic trees and rejects type mutations in both syntaxes" do
    random = Random.new(1072)
    60.times do
      expr = random.rand(1..4).times.reduce("num") do |s, _index|
        "(#{s} #{%w[+ - *].sample(random:)} #{random.rand(10)})"
      end
      op = %w[< <= == >= >].sample(random:)
      equivalent(:increment, "expect(subject.increment(num)).to be #{op} #{expr}",
                 "assert_operator(SampleCalculator.new.increment(num), :#{op}, #{expr})")
      expect { proof(:increment, "expect(num).to be #{op} (#{expr} > 0)") }.to raise_error(RSpecLean::SpecificationError)
      expect { proof(:increment, "assert_operator(num, :#{op}, (#{expr} > 0))", :minitest) }
        .to raise_error(RSpecLean::SpecificationError)
    end
  end
end

RSpec.describe RSpecLean::Analyzer::Validator do
  include ProofExamples

  it "rejects mismatched receivers, helper overrides and setup" do
    block = "prove(:increment, num: Integer) { |num| expect(subject.increment(num)).to eq(num) }"
    ["describe String do", "describe SampleCalculator do; let(:subject) { raise }"].each do |group|
      expect { validate("#{group}; #{block}; end", :increment, { num: Integer }, :rspec) }
        .to raise_error(RSpecLean::SpecificationError, /:1:/)
    end
    text = "class Example; def setup; end; assert_proof(SampleCalculator, :increment, num: Integer) " \
           "{ |num| assert_equal(num, SampleCalculator.new.increment(num)) }; end"
    expect { validate(text, :increment, { num: Integer }, :minitest) }
      .to raise_error(RSpecLean::SpecificationError, /:1:/)
  end

  it "rejects unsupported Minitest assertions and nonboolean claims" do
    ["refute(num)", "assert(num)", "assert_operator(num, :!=, num)", "assert_equal(num, subject.increment(num))",
     "assert_equal(num, SampleCalculator.new.increment(num)) if num"].each do |body|
      expect { proof(:increment, body, :minitest) }.to raise_error(RSpecLean::SpecificationError, /:2:/)
    end
  end
end

RSpec.describe RSpecLean::Analyzer::TypeChecker do
  it "rejects a translated signature inconsistent with the declaration" do
    loc = RSpecLean::IR::Location.new("sample.rb", 4, 0)
    value = RSpecLean::IR::Literal.new(1, loc)
    function = RSpecLean::IR::Function.new(:one, [], value, loc)
    claim = RSpecLean::IR::Binary.new(:==, value, value, loc)
    obligation = RSpecLean::IR::Obligation.new(claim, nil, loc)
    theorem = RSpecLean::IR::Theorem.new(function, [], [], [obligation], loc)
    spec = RSpecLean::Specification.new(SampleCalculator, :increment, {}, proc {}, :rspec, ["proof.rb", 1])
    expect { described_class.new.check(theorem, spec) }.to raise_error(RSpecLean::SpecificationError, /sample.rb:4:/)
  end
end

module CalculatorExamples
  class SampleCalculator
    def increment(num) = num + 1
  end
end

RSpec.describe RSpecLean::Analyzer::Validator do
  include ProofExamples

  it "joins assignments made on both paths" do
    body = "if num >= other; r = num; else; r = other; end; expect(r).to eq(subject.max(num, other))"
    value = proof(:max, body).obligations.first.claim.left
    expect([value.consequent.name, value.alternative.name]).to eq(%i[num other])
  end

  it "keeps the previous value on the skipped path" do
    body = "r = num; r = other if num > other; expect(r).to eq(num)"
    value = proof(:max, body).obligations.first.claim.left
    expect([value.consequent.name, value.alternative.name]).to eq(%i[other r])
  end

  it "rejects a read with an unassigned path" do
    expect { proof(:increment, "r = num if num > 0; expect(r).to eq(num)") }
      .to raise_error(RSpecLean::SpecificationError)
  end
end

RSpec.describe RSpecLean::Analyzer::Validator do
  include ProofExamples

  let(:declaration) { "prove(:increment, num: Integer) { |num| expect(subject.increment(num)).to eq(num) }" }

  ["def subject; end", "define_method(:described_class) {}", "shared_context('x') { subject {} }",
   "let(:subject) {} if flag", "before { allow(x).to receive(:increment) }", "around {}",
   "Integer.define_method(:+) {}", "Numeric.alias_method(:abs, :-@)",
   "using Changed", "class Integer; end", "module Comparable; end", "Numeric.class_eval {}"].each do |setup|
    it "rejects #{setup}" do
      expect { validate("#{setup}; #{declaration}", :increment, { num: Integer }, :rspec) }
        .to raise_error(RSpecLean::SpecificationError, /unsupported/)
    end
  end

  it "rejects a stub around a Minitest declaration" do
    text = "x.stub(:add, 1) { assert_proof(SampleCalculator, :increment, num: Integer) { |num| assert(num > 0) } }"
    expect { validate(text, :increment, { num: Integer }, :minitest) }.to raise_error(RSpecLean::SpecificationError)
  end
end

RSpec.describe RSpecLean::Analyzer::Validator do
  include ProofExamples

  let(:nested) do
    "module CalculatorExamples; RSpec.describe SampleCalculator do; " \
      "prove(:increment, num: Integer) { |num| expect(SampleCalculator.new.increment(num)).to eq(num) }; end; end"
  end

  it "resolves the group and constructor in their lexical namespace" do
    validate(nested, :increment, { num: Integer }, :rspec, CalculatorExamples::SampleCalculator)
  end

  it "rejects a shadowed constructor" do
    text = nested.sub("describe SampleCalculator", "describe ::SampleCalculator")
    expect { validate(text, :increment, { num: Integer }, :rspec) }.to raise_error(RSpecLean::SpecificationError)
  end

  it "allows explicitly rooted references under shadowing" do
    validate(nested.gsub("SampleCalculator", "::SampleCalculator"), :increment, { num: Integer }, :rspec)
  end
end

RSpec.describe RSpecLean::Analyzer::Validator do
  include ProofExamples

  it "checks the entire implementation file for refinements" do
    reader = RSpecLean::Source::SourceReader
    document = Struct.new(:text, :path).new("#{File.read(__FILE__)}\nusing Changed", __FILE__)
    allow(reader).to receive(:read).and_call_original
    allow(reader).to receive(:read).with(__FILE__).and_return(document)
    expect { proof(:increment, "expect(num).to eq(num)") }.to raise_error(RSpecLean::SpecificationError, /unsupported/)
  end
end
