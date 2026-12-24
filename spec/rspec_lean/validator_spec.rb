# frozen_string_literal: true

require "spec_helper"
require "tempfile"
require "minitest"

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

  it "keeps every branch condition, even of a branch that asserts nothing" do
    theorem = proof(:absolute, <<~SPEC)
      if num > 0
      elsif num == 0
      end
      expect(subject.absolute(num)).to eq(subject.absolute(num))
    SPEC
    first, second = theorem.conditions
    expect(first.operator).to eq(:>)
    expect(second.operator).to eq(:"&&")
    expect(second.left.argument).to eq(first)
    expect(second.right.operator).to eq(:==)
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
    stub_const("Example", Class.new)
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

    singleton_spec = RSpecLean::Specification.new(SampleCalculator, :one, {}, proc {}, :rspec, ["proof.rb", 1],
                                                  :singleton)
    expect { described_class.new.check(theorem, singleton_spec) }
      .to raise_error(RSpecLean::SpecificationError, /inconsistent signature/)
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
    theorem = proof(:max, body)
    expect(theorem.obligations.first.claim.left.name).to eq(theorem.bindings.last.name)
    value = theorem.bindings.last.value
    expect(theorem.bindings.take(2).map { |item| item.value.name }).to eq(%i[num other])
    expect([value.consequent.name, value.alternative.name]).to eq(theorem.bindings.take(2).map(&:name))
  end

  it "keeps the previous value on the skipped path" do
    body = "r = num; r = other if num > other; expect(r).to eq(num)"
    theorem = proof(:max, body)
    expect(theorem.obligations.first.claim.left.name).to eq(theorem.bindings.last.name)
    value = theorem.bindings.last.value
    expect(theorem.bindings[1].value.name).to eq(:other)
    expect([value.consequent.name, value.alternative.name]).to eq([theorem.bindings[1].name, :r])
  end

  it "rejects a read with an unassigned path" do
    expect { proof(:increment, "r = num if num > 0; expect(r).to eq(num)") }
      .to raise_error(RSpecLean::SpecificationError)
  end
end

RSpec.describe RSpecLean::Analyzer::Validator do
  include ProofExamples

  let(:declaration) { "prove(:increment, num: Integer) { |num| expect(subject.increment(num)).to eq(num) }" }

  ["def subject; end", "define_method(:described_class) {}", "let(:subject) {} if flag",
   "let(name) {} if flag", "let!(:described_class) {}", "before { allow(x).to receive(:increment) }",
   "around {}", "include_context 'external'", "include_examples 'external'", "it_behaves_like 'external'",
   "include Helpers", "using Changed"].each do |setup|
    it "rejects #{setup}" do
      text = "describe SampleCalculator do; #{setup}; #{declaration}; end"
      expect { validate(text, :increment, { num: Integer }, :rspec) }
        .to raise_error(RSpecLean::SpecificationError, /unsupported/)
    end
  end

  it "accepts unrelated helpers, shared definitions and sibling hooks" do
    text = "shared_context('other') { subject {} }; describe SampleCalculator do; let(:x) { 1 }; " \
           "context('other') { before { allow(x).to receive(:add) }; subject {} }; #{declaration}; end"
    validate(text, :increment, { num: Integer }, :rspec)
  end

  %w[include include_context include_examples before].each do |method|
    it "rejects configured #{method}" do
      text = "RSpec.configure { |config| config.#{method} Helpers }; describe SampleCalculator do; #{declaration}; end"
      expect { validate(text, :increment, { num: Integer }, :rspec) }.to raise_error(RSpecLean::SpecificationError)
    end
  end
end

RSpec.describe RSpecLean::Analyzer::Validator do
  include ProofExamples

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

RSpec.describe RSpecLean::Analyzer::Validator do
  include ProofExamples

  before { stub_const("Example", Class.new(Minitest::Test)) }

  let(:assertion) do
    "assert_proof(SampleCalculator, :increment, num: Integer) " \
      "{ |num| assert_equal(num, SampleCalculator.new.increment(num)) }"
  end

  ["define_method(:setup) {}", "alias_method :setup, :prepare", "alias setup prepare",
   "def before_setup; end", "def after_setup; end", "def before_teardown; end",
   "def after_teardown; end"].each do |setup|
    it "rejects #{setup}" do
      text = "class Example < Minitest::Test; #{setup}; def test_x; #{assertion}; end; end"
      expect { validate(text, :increment, { num: Integer }, :minitest) }
        .to raise_error(RSpecLean::SpecificationError, /unsupported (def|symbol|alias)/)
    end
  end

  it "ignores another test class's setup" do
    text = "class Other; def setup; end; end; class Example; def test_x; #{assertion}; end; end"
    validate(text, :increment, { num: Integer }, :minitest)
  end

  it "resolves a top-level Minitest target and constructor inside a module" do
    stub_const("MyApp", Module.new)
    stub_const("MyApp::Example", Class.new)
    text = "module MyApp; class Example; def test_x; #{assertion}; end; end; end"
    validate(text, :increment, { num: Integer }, :minitest)
  end
end

RSpec.describe RSpecLean::Analyzer::Validator do
  include ProofExamples

  it "resolves a top-level RSpec target inside a module" do
    stub_const("MyApp", Module.new)
    text = "module MyApp; RSpec.describe SampleCalculator do; prove(:increment, num: Integer) " \
           "{ |num| expect(subject.increment(num)).to eq(num) }; end; end"
    validate(text, :increment, { num: Integer }, :rspec)
  end
end

RSpec.describe RSpecLean::Analyzer::Validator do
  include ProofExamples

  it "rejects a test class inheriting unknown setup" do
    stub_const("ParentTest", Class.new(Minitest::Test))
    stub_const("ChildTest", Class.new(ParentTest))
    text = "class ChildTest < ParentTest; assert_proof(SampleCalculator, :increment, num: Integer) " \
           "{ |num| assert(num > 0) }; end"
    expect { validate(text, :increment, { num: Integer }, :minitest) }
      .to raise_error(RSpecLean::SpecificationError, /unsupported constant_read_node ParentTest/)
  end

  it "keeps 30 conditional squarings linear in the theorem" do
    updates = 30.times.map { |i| "r = r * r if num > #{i}" }
    theorem = proof(:increment, ["r = num", *updates, "expect(r).to eq(num)"].join("\n"))
    expect(theorem.bindings.size).to eq(61)
    theorem.bindings.drop(1).each_slice(2) do |square, merge|
      expect(square.value.left).to be_a(RSpecLean::IR::Variable)
      expect(square.value.right).to eq(square.value.left)
      expect(merge.value.consequent.name).to eq(square.name)
      expect(merge.value.alternative).to eq(square.value.left)
    end
  end
end

RSpec.describe RSpecLean::Analyzer::Validator do
  [[Integer, :+], [Object, :!=], [BasicObject, :!]].each do |owner, name|
    it "rejects a loaded replacement of #{owner}##{name}" do
      spec = RSpecLean::Specification.new(SampleCalculator, :increment, { num: Integer }, proc {},
                                          :rspec, [__FILE__, 1])
      original = owner.instance_method(name)
      begin
        owner.define_method(name) { |*| false }
        result = RSpecLean.verify(spec)
        described_class.new.validate(spec)
      rescue RSpecLean::SpecificationError => e
        failure = e
      ensure
        owner.remove_method(name)
        owner.define_method(name, original) if original.owner.equal?(owner)
      end
      expect(result.reason).to match(/core/)
      expect(failure.message).to match(/core/)
    end
  end
end

RSpec.describe RSpecLean::Analyzer::Validator, "value boundaries" do
  include ProofExamples

  it "rejects implicit truthiness, invalid encoding, conversions and unsupported String operations" do
    ['expect("").to eq("") if ""', "expect(!nil).to eq(true)", 'expect("a").to be("a")',
     'expect("\xFF").to eq("")', %(expect("\#{num}").to eq("")), 'expect("a" + num).to eq("a")',
     'expect("a".match?(/a/)).to be(true)', 'expect("a".present?).to be(true)'].each do |body|
      expect { proof(:increment, body) }.to raise_error(RSpecLean::SpecificationError)
    end
  end

  it "rejects a Minitest assert_equal whose expected value may be nil" do
    ["assert_equal(nil, num)", "assert_equal(nil, nil)", "assert_equal((num > 0 ? 1 : nil), num)"].each do |body|
      expect { proof(:increment, body, :minitest) }.to raise_error(RSpecLean::SpecificationError, /assert_equal/)
    end
    expect(proof(:increment, "assert_equal(num, (num > 0 ? num : nil))", :minitest)).to be_a(RSpecLean::IR::Theorem)
    expect(proof(:increment, "assert_nil((num > 0 ? nil : nil))", :minitest)).to be_a(RSpecLean::IR::Theorem)
  end
end

# Class with custom initialize, both instance and class methods, and keyword parameters.
class DualMethodService
  def initialize(seed)
    @seed = seed
  end

  def add(left, right) = left + right

  def self.add(left, right) = left - right
  def self.shift(base, delta:) = base + delta

  class << self
    def subtract(minuend:, subtrahend:) = minuend - subtrahend
    def stateful(num) = @count + num
    def dynamic_self(num) = send(:add, num, num)
  end
end

# Pure module_function examples covering all three declaration styles.
module PureMathHelpers
  def self.self_inc(value:) = value + 1

  module_function def clamp_nonneg(value:) # rubocop:disable Style/AccessModifierDeclarations
    value < 0 ? 0 : value # rubocop:disable Style/MinMaxComparison
  end

  def offset(base, delta:) = base + delta
  module_function :offset

  module_function

  def positive?(value:) = value > 0
end

# Helper for validating inline singleton and keyword proof snippets.
module SingletonProofHelper
  def validate_source(text, target:, name:, params:, syntax: :rspec)
    Tempfile.create do |file|
      file.write(text)
      file.flush
      spec = RSpecLean::Specification.new(target, name, params, proc { raise }, syntax, [file.path, 1], :singleton)
      described_class.new.validate(spec)
    end
  end

  def validate_both(target, name, params, rspec_body, minitest_body)
    names = params.keys
    decls = names.map { |k| "#{k}: Integer" }.join(", ")
    rspec_ir = validate_source("prove '.#{name}', #{decls} do |#{names.join(', ')}|\n#{rspec_body}\nend",
                               target:, name:, params:, syntax: :rspec)
    minitest_src = "assert_proof #{target.name}, '.#{name}', #{decls} do |#{names.join(', ')}|\n#{minitest_body}\nend"
    minitest_ir = validate_source(minitest_src, target:, name:, params:, syntax: :minitest)
    expect(rspec_ir).to eq(minitest_ir)
    expect(rspec_ir.target).to be_singleton
  end
end

RSpec.describe RSpecLean::Analyzer::Validator, "class methods, module_function, and keywords" do
  include SingletonProofHelper

  it "validates def self.m, class << self, and all module_function forms identically in RSpec and Minitest" do
    [
      [DualMethodService, :shift, { base: Integer, delta: Integer },
       "expect(described_class.shift(base, delta:)).to eq(base + delta)",
       "assert_equal(base + delta, DualMethodService.shift(base, delta: delta))"],
      [DualMethodService, :subtract, { minuend: Integer, subtrahend: Integer },
       "expect(described_class.subtract(subtrahend:, minuend:)).to eq(minuend - subtrahend)",
       "assert_equal(minuend - subtrahend, DualMethodService.subtract(subtrahend: subtrahend, minuend: minuend))"],
      [PureMathHelpers, :self_inc, { value: Integer },
       "expect(described_class.self_inc(value:)).to eq(value + 1)",
       "assert_equal(value + 1, PureMathHelpers.self_inc(value: value))"],
      [PureMathHelpers, :clamp_nonneg, { value: Integer },
       "expect(described_class.clamp_nonneg(value:)).to be >= 0",
       "assert_operator(PureMathHelpers.clamp_nonneg(value: value), :>=, 0)"],
      [PureMathHelpers, :offset, { base: Integer, delta: Integer },
       "expect(PureMathHelpers.offset(base, delta:)).to eq(base + delta)",
       "assert_equal(base + delta, PureMathHelpers.offset(base, delta: delta))"],
      [PureMathHelpers, :positive?, { value: Integer },
       "expect(described_class.positive?(value:)).to eq(true) if value > 0",
       "assert(PureMathHelpers.positive?(value: value)) if value > 0"]
    ].each { |args| validate_both(*args) }
  end
end

RSpec.describe RSpecLean::Analyzer::Validator, "singleton ordering and separation" do
  include SingletonProofHelper

  it "maps reordered call-site keyword arguments into canonical parameter order" do
    params = { minuend: Integer, subtrahend: Integer }
    text = "prove '.subtract', minuend: Integer, subtrahend: Integer do |minuend, subtrahend|\n" \
           "expect(described_class.subtract(subtrahend: minuend, minuend: subtrahend)).to eq(subtrahend - minuend)\nend"
    theorem = validate_source(text, target: DualMethodService, name: :subtract, params:)
    expect(theorem.target.parameters.map(&:kind)).to eq(%i[keyword keyword])
    expect(theorem.obligations.first.claim.left.arguments.map(&:name)).to eq(%i[subtrahend minuend])
  end

  it "separates #add from .add and rejects stateful, dynamic, or misdirected singleton proofs" do
    params = { left: Integer, right: Integer }
    class_add = "prove '.add', left: Integer, right: Integer do |left, right|\n" \
                "expect(described_class.add(left, right)).to eq(left - right)\nend"
    expect(validate_source(class_add, target: DualMethodService, name: :add, params:).target.body.operator).to eq(:-)
    [class_add.sub("described_class.add", "subject.add"),
     "RSpec.describe PureMathHelpers do; #{class_add.tr("\n", '; ')}; end"].each do |src|
      expect { validate_source(src, target: DualMethodService, name: :add, params:) }
        .to raise_error(RSpecLean::SpecificationError)
    end
    %i[stateful dynamic_self].each do |bad|
      src = "prove '.#{bad}', num: Integer do |num|\nexpect(described_class.#{bad}(num)).to eq(num)\nend"
      expect { validate_source(src, target: DualMethodService, name: bad, params: { num: Integer }) }
        .to raise_error(RSpecLean::SpecificationError)
    end
  end
end

# Assignment-style methods whose call expressions evaluate to the assigned value in Ruby.
class SetterService
  def level=(value)
    value + 1
  end

  def self.level=(value)
    value + 1
  end

  def self.[]=(key, value)
    key + value
  end
end

RSpec.describe RSpecLean::Analyzer::Validator, "assignment calls" do
  include SingletonProofHelper
  include ProofExamples

  it "rejects proofs that call a setter or index assignment target" do
    {
      ".level=" => ["value", "expect(described_class.level = value).to eq(value + 1)", { value: Integer }],
      ".[]=" => ["key, value", "expect(described_class[key] = value).to eq(key + value)",
                 { key: Integer, value: Integer }]
    }.each do |label, (names, body, params)|
      decls = params.keys.map { |key| "#{key}: Integer" }.join(", ")
      src = "prove '#{label}', #{decls} do |#{names}|\n#{body}\nend"
      expect { validate_source(src, target: SetterService, name: label.delete_prefix(".").to_sym, params:) }
        .to raise_error(RSpecLean::SpecificationError)
    end
    src = "prove :level=, value: Integer do |value|\nexpect(subject.level = value).to eq(value + 1)\nend"
    expect { validate(src, :level=, { value: Integer }, :rspec, SetterService) }
      .to raise_error(RSpecLean::SpecificationError)
  end
end
