# frozen_string_literal: true

# rubocop:disable Metrics/BlockLength

require "spec_helper"
require "tempfile"
require "tmpdir"

# Fixtures for validating division, min/max, clamp, between?, predicates, and constants.
module CalculationFixtures
  PRIVATE_LIMIT = 7
  private_constant :PRIVATE_LIMIT
  OUTER_LIMIT = 100
  OUTER_PREFIX = "[ok] "
  FLOAT_CONST = 1.5
  ARRAY_CONST = [1, 2].freeze
  NIL_CONST = nil

  class CustomString < String; end
  SUBCLASS_STRING = CustomString.new("bad")

  SINGLETON_STRING = +"bad"
  def SINGLETON_STRING.+(other) = other

  BINARY_STRING = "\xFF".b

  class Parent
    PARENT_LIMIT = 50
  end

  class Sample < Parent
    LOCAL_LIMIT = 10
    LOCAL_TAG = "tag"

    def self.div(num) = num
    def local_limit(val) = val + LOCAL_LIMIT
    def private_limit(val) = val + PRIVATE_LIMIT
    def invalid_limit(val) = val + CalculationFixtures::PRIVATE_LIMIT
    def divide(num, denom) = num / denom
    def keyword_divide(num:, denom:) = num / denom
    def mod_op(num, denom) = num % denom
    def div_method(num, denom) = num.div(denom)
    def modulo_method(num, denom) = num.modulo(denom)
    def pair_min(left, right) = [left, right].min
    def pair_max(left, right) = [left, right].max
    def clamped(val, low, high) = val.clamp(low, high)
    def in_range(val, low, high) = val.between?(low, high)
    def preds(val) = val.zero? || val.positive? || val.negative? || val.even? || val.odd?
    def uses_constants(val) = [val + LOCAL_LIMIT + OUTER_LIMIT + PARENT_LIMIT, ::CalculationFixtures::OUTER_LIMIT].min
    def uses_string_const(text) = "#{OUTER_PREFIX}#{LOCAL_TAG}:#{text}"
    def uses_float_const(val) = val + FLOAT_CONST
    def uses_array_const(val) = val + ARRAY_CONST
    def uses_nil_const(val) = val == NIL_CONST
    def uses_subclass_str(text) = SUBCLASS_STRING + text
    def uses_singleton_str(text) = SINGLETON_STRING + text
    def uses_binary_str(text) = BINARY_STRING + text
    def uses_missing_const(val) = val + UNDEFINED_CONSTANT
    def bad_triple_min(val) = [val, 1, 2].min
    def bad_single_min(val) = [val].min
    def bad_string_min(text) = [text, "a"].min
    def bad_clamp_range(val) = val.clamp(0..10)
    def bad_clamp_nil(val) = val.clamp(0, nil)
    def bad_pred_type(text) = text.zero?

    class << self
      EIGEN_LIMIT = 7

      def shifted(val) = val + LOCAL_LIMIT + EIGEN_LIMIT
    end
  end
end

RSpec.describe RSpecLean::Analyzer::Validator, "division, min/max, clamp, predicates and constants" do
  def validate_sample(name, params, body, syntax: :rspec, kind: :instance, klass: CalculationFixtures::Sample)
    decls = params.map { |k, t| "#{k}: #{t == RSpecLean::Boolean ? 'RSpecLean::Boolean' : t.name}" }.join(", ")
    selector = kind == :singleton ? %(".#{name}") : ":#{name}"
    prefix = syntax == :rspec ? "prove" : "assert_proof #{klass.name},"
    text = "#{prefix} #{selector}, #{decls} do |#{params.keys.join(', ')}|\n#{body}\nend\n"
    Tempfile.create do |file|
      file.write(text)
      file.flush
      spec = RSpecLean::Specification.new(klass, name, params, proc { raise }, syntax, [file.path, 1], kind)
      described_class.new.validate(spec)
    end
  end

  it "translates /, %, div, modulo, [a, b].min, [a, b].max, clamp, between? and integer predicates" do
    two = { num: Integer, denom: Integer }
    div_th = validate_sample(:divide, two, "expect(subject.divide(num, denom)).to eq(num.div(denom))")
    expect(div_th.target.body).to have_attributes(class: RSpecLean::IR::Binary, operator: :/, type: :integer)
    expect(validate_sample(:div_method, two, "expect(subject.div_method(num, denom)).to eq(num / denom)").target.body)
      .to have_attributes(class: RSpecLean::IR::Binary, operator: :/)

    mod_th = validate_sample(:mod_op, two, "expect(subject.mod_op(num, denom)).to eq(num.modulo(denom))")
    expect(mod_th.target.body).to have_attributes(class: RSpecLean::IR::Binary, operator: :%, type: :integer)
    expect(validate_sample(:modulo_method, two,
                           "expect(subject.modulo_method(num, denom)).to eq(num % denom)").target.body)
      .to have_attributes(class: RSpecLean::IR::Binary, operator: :%)

    pair = { left: Integer, right: Integer }
    expect(validate_sample(:pair_min, pair,
                           "expect(subject.pair_min(left, right)).to eq([left, right].min)").target.body)
      .to have_attributes(class: RSpecLean::IR::Binary, operator: :min, type: :integer)
    expect(validate_sample(:pair_max, pair,
                           "expect(subject.pair_max(left, right)).to eq([left, right].max)").target.body)
      .to have_attributes(class: RSpecLean::IR::Binary, operator: :max, type: :integer)

    three = { val: Integer, low: Integer, high: Integer }
    expect(validate_sample(:clamped, three,
                           "expect(subject.clamped(val, low, high)).to eq(val.clamp(low, high))").target.body)
      .to have_attributes(class: RSpecLean::IR::Send, name: :clamp, type: :integer)
    expect(validate_sample(:in_range, three,
                           "expect(subject.in_range(val, low, high)).to eq(val.between?(low, high))").target.body)
      .to have_attributes(class: RSpecLean::IR::Send, name: :between?, type: :boolean)

    preds = validate_sample(:preds, { val: Integer }, "expect(subject.preds(val)).to eq(true)")
    expect(preds.target.body.type).to eq(:boolean)
  end

  it "resolves loaded Integer and plain UTF-8 String constants in methods, eigenclasses, and proof blocks" do
    th = validate_sample(:uses_constants, { val: Integer },
                         "expect(subject.uses_constants(val)).to be <= CalculationFixtures::OUTER_LIMIT")
    expect(RSpecLean::IR::Evaluator.evaluate(th.target.body, { val: 5 })).to eq(100)

    str_expected = "CalculationFixtures::OUTER_PREFIX + CalculationFixtures::Sample::LOCAL_TAG + ':' + text"
    str_th = validate_sample(:uses_string_const, { text: String },
                             "expect(subject.uses_string_const(text)).to eq(#{str_expected})")
    expect(RSpecLean::IR::Evaluator.evaluate(str_th.target.body, { text: "x" })).to eq("[ok] tag:x")

    shifted_body = "expect(described_class.shifted(val)).to eq(val + CalculationFixtures::Sample::LOCAL_LIMIT + 7)"
    eigen = validate_sample(:shifted, { val: Integer }, shifted_body, kind: :singleton)
    expect(RSpecLean::IR::Evaluator.evaluate(eigen.target.body, { val: 3 })).to eq(20)
  end

  it "respects Ruby's visibility and ancestor rules for qualified constants" do
    stub_const("APPLICATION_LIMIT", 77)
    params = { val: Integer }
    th = validate_sample(:private_limit, params, "expect(subject.private_limit(val)).to eq(val + 7)")
    expect(th.target.body.right.value).to eq(7)
    expect { validate_sample(:invalid_limit, params, "expect(subject.invalid_limit(val)).to eq(val + 7)") }
      .to raise_error(RSpecLean::SpecificationError)

    %w[CalculationFixtures::PRIVATE_LIMIT CalculationFixtures::Sample::APPLICATION_LIMIT].each do |path|
      expect { validate_sample(:private_limit, params, "expect(val).to eq(#{path})") }
        .to raise_error(RSpecLean::SpecificationError)
    end
    valid = "expect(CalculationFixtures::Sample::PARENT_LIMIT).to eq(::APPLICATION_LIMIT)"
    expect(validate_sample(:private_limit, params, valid).obligations.first.claim.right.value).to eq(77)
  end

  it "does not borrow constants from a replacement class after reloading" do
    original = CalculationFixtures::Sample
    replacement = Class.new
    replacement.const_set(:LOCAL_LIMIT, 42)
    stub_const("CalculationFixtures::Sample", replacement)
    expect(original.new.local_limit(0)).to eq(10)
    expect do
      validate_sample(:local_limit, { val: Integer }, "expect(subject.local_limit(val)).to eq(val + 42)",
                      klass: original)
    end.to raise_error(RSpecLean::SpecificationError)
  end

  it "keeps primitive calls on constants distinct from a singleton target of the same name" do
    body = "expect(CalculationFixtures::OUTER_LIMIT.div(num)).to eq(CalculationFixtures::Sample.div(num))"
    th = validate_sample(:div, { num: Integer }, body, kind: :singleton)
    expect(th.obligations.first.claim.left).to have_attributes(class: RSpecLean::IR::Binary, operator: :/)
    expect(th.obligations.first.claim.right).to be_a(RSpecLean::IR::Call)
    expect(RSpecLean::Counterexample::Search.new.call(th).candidate.error).to eq(:zero_division)
  end

  it "rejects nonstandard constants without calling their methods" do
    text = +"text"
    def text.encoding = raise("unexpected encoding")
    other = Object.new
    def other.equal?(*) = raise("unexpected equality")
    def other.is_a?(*) = raise("unexpected type check")
    hidden = +"text"
    class << hidden
      private

      def +(other) = other
    end
    copy = +"copy"
    class << copy
      private

      def initialize_copy(*) = raise("unexpected copy")
    end
    stub_const("CUSTOM_COPY", copy)
    stub_const("CUSTOM_TEXT", text)
    stub_const("CUSTOM_VALUE", other)
    stub_const("HIDDEN_METHOD", hidden)
    %w[CUSTOM_TEXT CUSTOM_VALUE CUSTOM_VALUE::VALUE HIDDEN_METHOD CUSTOM_COPY].each do |path|
      expect { validate_sample(:uses_string_const, { text: String }, "expect(#{path}).to eq(text)") }
        .to raise_error(RSpecLean::SpecificationError), path
    end
  end

  it "rejects non-Integer/String, non-plain String, unloaded, and invalid operation shapes" do
    %i[uses_float_const uses_array_const uses_nil_const uses_missing_const
       bad_triple_min bad_single_min bad_clamp_range bad_clamp_nil].each do |name|
      expect { validate_sample(name, { val: Integer }, "expect(subject.#{name}(val)).to eq(val)") }
        .to raise_error(RSpecLean::SpecificationError), name.to_s
    end
    %i[uses_subclass_str uses_singleton_str uses_binary_str bad_string_min bad_pred_type].each do |name|
      expect { validate_sample(name, { text: String }, "expect(subject.#{name}(text)).to eq(text)") }
        .to raise_error(RSpecLean::SpecificationError), name.to_s
    end

    ["expect(num.min(denom)).to eq(num)", "expect([num].min).to eq(num)", "expect([num, denom, 1].min).to eq(num)",
     "expect(num.clamp(0..10)).to eq(num)", "expect(num.clamp(0, nil)).to eq(num)",
     "expect(num.between?(0)).to eq(true)", "expect(num.zero?(1)).to eq(true)",
     "expect(CalculationFixtures::FLOAT_CONST).to eq(1)",
     "expect(CalculationFixtures::MISSING_CONST).to eq(1)"].each do |body|
      expect { validate_sample(:divide, { num: Integer, denom: Integer }, body) }
        .to raise_error(RSpecLean::SpecificationError), body
    end
  end

  it "never triggers autoload when resolving constants in methods or proof blocks" do
    Dir.mktmpdir do |dir|
      flag_file = File.join(dir, "lazy_const.rb")
      File.write(flag_file, "$rspec_lean_autoload_triggered = true\nLAZY_VAL = 42\n")
      $rspec_lean_autoload_triggered = false

      mod = Module.new
      mod.autoload(:LAZY_VAL, flag_file)
      stub_const("AutoloadSandbox", mod)

      shadow = Module.new
      shadow.const_set(:SHADOWED_VAL, 99)
      inner = Class.new
      inner.autoload(:SHADOWED_VAL, flag_file)
      shadow.const_set(:Inner, inner)
      stub_const("AutoloadShadow", shadow)

      # Direct autoload reference in proof block
      expect do
        validate_sample(:divide, { num: Integer, denom: Integer },
                        "expect(num).to eq(AutoloadSandbox::LAZY_VAL)")
      end.to raise_error(RSpecLean::SpecificationError)
      expect($rspec_lean_autoload_triggered).to be(false)

      # Shadowed autoload inside class must not load or fall through to outer constant
      inner_file = File.join(dir, "inner_class.rb")
      File.write(inner_file, <<~RUBY)
        module AutoloadShadow
          class Inner
            def read_val(val)
              val + SHADOWED_VAL
            end
          end
        end
      RUBY
      load inner_file

      expect do
        validate_sample(:read_val, { val: Integer }, "expect(subject.read_val(val)).to eq(val)",
                        klass: AutoloadShadow::Inner)
      end.to raise_error(RSpecLean::SpecificationError)
      expect($rspec_lean_autoload_triggered).to be(false)
    end
  end

  it "guards local bindings inside if blocks so evaluator skips unreached division by zero" do
    th = validate_sample(:divide, { num: Integer, denom: Integer }, <<~SPEC)
      if denom > 0
        q = subject.divide(num, denom)
        expect(q * denom + num % denom).to eq(num)
      end
    SPEC
    expect(th.bindings.first.guard).not_to be_nil
    outcome = RSpecLean::Counterexample::Search.new.call(th)
    expect(outcome.candidate).to be_nil
    expect(outcome.checked).to be > 0
  end

  it "reports the first reachable failure across claims, conditions and assignments" do
    params = { num: Integer, denom: Integer }
    search = RSpecLean::Counterexample::Search.new
    body = "expect(1 / denom).to eq(0)\nx = num.clamp(2, 1)"
    candidate = search.call(validate_sample(:divide, params, body)).candidate
    expect(candidate.error).to eq(:zero_division)
    expect(candidate.location.last).to eq(2)
    expect(candidate.binding_count).to eq(0)

    overflow = RbConfig::LIMITS.fetch("LONG_MAX") + 1
    body = "if [].fetch(#{overflow}, 1) == 0\nend\nx = num.clamp(2, 1)\nexpect(x).to eq(x)"
    expect(search.call(validate_sample(:divide, params, body)).candidate).to be_nil
  end

  it "evaluates assert_equal operands and keyword arguments in source order" do
    params = { num: Integer, denom: Integer }
    assertion = "assert_equal(1 / denom, num.clamp(2, 1))"
    proof = "expect(subject.keyword_divide(denom: 1 / denom, num: num.clamp(2, 1))).to eq(0)"
    [validate_sample(:divide, params, assertion, syntax: :minitest),
     validate_sample(:keyword_divide, params, proof)].each do |th|
      expect(RSpecLean::Counterexample::Search.new.call(th).candidate.error).to eq(:zero_division)
    end
  end

  it "keeps large locals in scope and supplies facts beyond the first 24 divisions" do
    body = ["x = num", *(["x = x + x"] * 6), *(1..25).map { |n| "q = num / #{n}" },
            "expect(subject.divide(x, denom)).to eq(x / denom) if denom.positive?"]
    th = validate_sample(:divide, { num: Integer, denom: Integer }, body.join("\n"))
    source = RSpecLean::Prover::Strategy.new(th).source
    tactics = source.lines.grep(/have :=/).last
    expect(tactics).to include("have := (let ", "rubyDivSpec", "(25 : Int)")
    expect(tactics.scan("rubyDivSpec").size).to be >= 26
  end

  it "quantifies division facts over array block parameters" do
    th = validate_sample(:divide, { num: Integer, denom: Integer },
                         "expect([num].map { |x| x / denom }).to eq([num / denom]) if denom.positive?")
    expect(RSpecLean::Prover::Strategy.new(th).source).to match(/have := \(fun .* : Int\) => rubyDivSpec/)
  end

  it "agrees with Ruby in IR::Evaluator across positive, negative, and bigint values" do
    dividends = [-(2**100), -7, -6, -1, 0, 1, 6, 7, 2**100]
    divisors = [-7, -2, -1, 1, 2, 7]
    div_th = validate_sample(:divide, { num: Integer, denom: Integer }, "expect(subject.divide(num, denom)).to eq(0)")
    mod_th = validate_sample(:mod_op, { num: Integer, denom: Integer }, "expect(subject.mod_op(num, denom)).to eq(0)")
    dividends.product(divisors).each do |a, b|
      expect(RSpecLean::IR::Evaluator.evaluate(div_th.target.body, { num: a, denom: b })).to eq(a / b)
      expect(RSpecLean::IR::Evaluator.evaluate(mod_th.target.body, { num: a, denom: b })).to eq(a % b)
    end
    expect { RSpecLean::IR::Evaluator.evaluate(div_th.target.body, { num: 7, denom: 0 }) }
      .to raise_error(ZeroDivisionError)
    clamp_th = validate_sample(:clamped, { val: Integer, low: Integer, high: Integer },
                               "expect(subject.clamped(val, low, high)).to eq(val)")
    expect { RSpecLean::IR::Evaluator.evaluate(clamp_th.target.body, { val: 5, low: 10, high: 1 }) }
      .to raise_error(ArgumentError)
  end
end

RSpec.describe RSpecLean::Counterexample::Search, "ZeroDivisionError and ArgumentError" do
  def validate_sample(name, params, body)
    decls = params.map { |k, t| "#{k}: #{t.name}" }.join(", ")
    Tempfile.create do |file|
      file.write("prove :#{name}, #{decls} do |#{params.keys.join(', ')}|\n#{body}\nend\n")
      file.flush
      spec = RSpecLean::Specification.new(CalculationFixtures::Sample, name, params, proc { raise },
                                          :rspec, [file.path, 1])
      RSpecLean::Analyzer::Validator.new.validate(spec)
    end
  end

  it "detects ZeroDivisionError and generates a counterexample_error Lean proof" do
    th = validate_sample(:divide, { num: Integer, denom: Integer },
                         "expect(subject.divide(num, denom)).to eq(num / denom)")
    outcome = described_class.new.call(th)
    expect(outcome.candidate).to be_exception
    expect(outcome.candidate.error).to eq(:zero_division)
    expect(outcome.candidate.inputs[:denom]).to eq(0)

    source = RSpecLean::Prover::Strategy.new(th).counterexample_source(outcome.candidate)
    expect(source).to include("theorem counterexample_error", "#print axioms counterexample_error", "subjectSafety")
  end

  it "isolates the exception being confirmed from other safety checks in the target" do
    th = validate_sample(:clamped, { val: Integer, low: Integer, high: Integer },
                         "expect(subject.clamped(val, 0, 10)).to eq(low / high)")
    strategy = RSpecLean::Prover::Strategy.new(th)
    expect(strategy.source).to include("subjectBounds")
    candidate = described_class.new.call(th).candidate
    expect(candidate.error).to eq(:zero_division)
    source = strategy.counterexample_source(candidate)
    expect(source).to include("theorem counterexample_error", "≠ 0")
    expect(source).not_to include("subjectBounds", "subjectSafety")
  end

  it "detects invalid clamp bounds ArgumentError and formats both errors clearly" do
    th = validate_sample(:clamped, { val: Integer, low: Integer, high: Integer },
                         "expect(subject.clamped(val, low, high)).to be >= low")
    outcome = described_class.new.call(th)
    expect(outcome.candidate).to be_exception
    expect(outcome.candidate.error).to eq(:clamp_bounds)
    expect(outcome.candidate.inputs[:low]).to be > outcome.candidate.inputs[:high]

    spec = RSpecLean::Specification.new(CalculationFixtures::Sample, :clamped,
                                        { val: Integer, low: Integer, high: Integer }, proc {}, :rspec,
                                        ["spec/clamp_spec.rb", 1])
    prover_result = RSpecLean::Prover::Result.new(
      outcome: :counterexample, status: nil,
      stdout: "'counterexample_error' does not depend on any axioms", stderr: "",
      counterexample: outcome.candidate.inputs, detail: outcome.candidate
    )
    verified = RSpecLean::Verifier.interpret(prover_result, spec)
    expect(verified).to be_counterexample
    expect(verified.message).to include("ArgumentError")
    expect(RSpecLean::FailureFormatter.format(spec, verified)).to include("ArgumentError", "low=", "high=")
  end
end

RSpec.describe RSpecLean::Analyzer::CoreMethods, "division, min/max, clamp, between? and predicates" do
  def intact_after(script)
    code = <<~RUBY
      $LOAD_PATH.unshift(#{File.expand_path('../../lib', __dir__).inspect})
      require "rspec_lean"
      #{script}
      begin
        print RSpecLean::Analyzer::CoreMethods.intact?
      rescue Exception
        print "refused"
      end
    RUBY
    IO.popen([RbConfig.ruby, "-e", code], err: File::NULL, &:read)
  end

  it "rejects replacements of newly supported core methods across Integer, Numeric, Comparable, and Array" do
    [
      "Integer.define_method(:div, Numeric.instance_method(:div))",
      "Array.define_method(:min, Enumerable.instance_method(:min))",
      "Integer.define_method(:div, &:itself)",
      "Integer.define_method(:div, &2.method(:div))",
      "Integer.define_method(:even?, &1.method(:even?))",
      "Array.define_method(:max, &[1].method(:max))",
      "class Integer; def /(*) = 0; end",
      "class Integer; def %(*) = 0; end",
      "class Integer; def div(*) = 0; end",
      "class Integer; def modulo(*) = 0; end",
      "class Integer; def zero? = true; end",
      "class Integer; def even? = true; end",
      "class Integer; def odd? = false; end",
      "class Integer; def positive? = true; end",
      "class Integer; def negative? = false; end",
      "class Numeric; def positive? = true; end",
      "class Numeric; def negative? = false; end",
      "class Integer; def clamp(*) = 0; end",
      "class Integer; def between?(*) = true; end",
      "module Comparable; def clamp(*) = 0; end",
      "module Comparable; def between?(*) = true; end",
      "class Array; def min(*) = 0; end",
      "class Array; def max(*) = 0; end"
    ].each do |script|
      expect(intact_after(script)).to eq("false").or(eq("refused")), script
    end
  end
end
# rubocop:enable Metrics/BlockLength
