# frozen_string_literal: true

require "tempfile"
require_relative "support/lean_toolchain"
require_relative "support/array_cases"

# Pure targets for differential semantics checks across class methods,
# module_function, and required keyword arguments.
class DifferentialClassMethods
  def self.shift(base, delta:) = base + delta

  class << self
    def difference(minuend:, subtrahend:) = minuend - subtrahend
  end
end

module DifferentialModuleFunctions
  module_function

  def clamp_nonneg(value:) = value < 0 ? 0 : value # rubocop:disable Style/MinMaxComparison
end

# Minimal pure evaluator for RSpecLean::IR expressions used in differential tests.
module IrEvaluator
  module_function

  def evaluate(expr, env, target = nil)
    case expr
    when RSpecLean::IR::Literal then expr.value
    when RSpecLean::IR::Variable then env.fetch(expr.name)
    when RSpecLean::IR::Unary then evaluate_unary(expr, env, target)
    when RSpecLean::IR::Binary then evaluate_binary(expr, env, target)
    else evaluate_composite(expr, env, target)
    end
  end

  def evaluate_composite(expr, env, target)
    case expr
    when RSpecLean::IR::Conditional
      branch = evaluate(expr.condition, env, target) ? expr.consequent : expr.alternative
      evaluate(branch, env, target)
    when RSpecLean::IR::Let
      evaluate(expr.body, env.merge(expr.name => evaluate(expr.value, env, target)), target)
    when RSpecLean::IR::Call then evaluate_call(expr, env, target)
    else raise ArgumentError, "unsupported IR node #{expr.class}"
    end
  end

  def evaluate_call(expr, env, target)
    args = expr.arguments.map { |arg| evaluate(arg, env, target) }
    call_env = target.parameters.zip(args).to_h { |param, value| [param.name, value] }
    evaluate(target.body, call_env, nil)
  end

  def evaluate_unary(expr, env, target)
    value = evaluate(expr.argument, env, target)
    { :-@ => -value, abs: value.abs, :! => !value }.fetch(expr.operator)
  end

  def evaluate_binary(expr, env, target)
    left = evaluate(expr.left, env, target)
    return left && evaluate(expr.right, env, target) if expr.operator == :"&&"
    return left || evaluate(expr.right, env, target) if expr.operator == :"||"

    left.public_send(expr.operator, evaluate(expr.right, env, target))
  end

  def validate_theorem(target, name, params, body)
    names = params.keys
    decls = names.map { |key| "#{key}: Integer" }.join(", ")
    Tempfile.create do |file|
      file.write("prove '.#{name}', #{decls} do |#{names.join(', ')}|\n#{body}\nend\n")
      file.flush
      spec = RSpecLean::Specification.new(target, name, params, proc {}, :rspec, [file.path, 1], :singleton)
      RSpecLean::Analyzer::Validator.new.validate(spec)
    end
  end

  DIFFERENTIAL_TARGETS = [
    [DifferentialClassMethods, :shift, { base: Integer, delta: Integer },
     "expect(described_class.shift(base, delta:)).to eq(base + delta)"],
    [DifferentialClassMethods, :difference, { minuend: Integer, subtrahend: Integer },
     "expect(described_class.difference(subtrahend:, minuend:)).to eq(minuend - subtrahend)"],
    [DifferentialModuleFunctions, :clamp_nonneg, { value: Integer },
     "expect(described_class.clamp_nonneg(value:)).to be >= 0"]
  ].freeze

  def generated_definitions
    DIFFERENTIAL_TARGETS.map do |args|
      fn = validate_theorem(*args).target
      RSpecLean::Generator::FunctionGenerator.new.generate(fn).sub("import RSpecLean.Ruby.Semantics\n", "")
    end
  end
end

RSpec.describe "Differential Ruby and IR semantics" do
  let(:values) { [-(2**100), -(2**63), -1, 0, 1, (2**63) - 1, 2**100] }

  it "agrees with Ruby for def self.m, class << self, module_function, and reordered keywords" do
    shift = IrEvaluator.validate_theorem(DifferentialClassMethods, :shift, { base: Integer, delta: Integer },
                                         "expect(described_class.shift(base, delta:)).to eq(base + delta)")
    diff = IrEvaluator.validate_theorem(
      DifferentialClassMethods, :difference, { minuend: Integer, subtrahend: Integer },
      "expect(described_class.difference(subtrahend: minuend, minuend: subtrahend)).to eq(subtrahend - minuend)"
    )
    clamp = IrEvaluator.validate_theorem(DifferentialModuleFunctions, :clamp_nonneg, { value: Integer },
                                         "expect(described_class.clamp_nonneg(value:)).to be >= 0")

    values.product(values).each do |x, y|
      expect(IrEvaluator.evaluate(shift.obligations.first.claim.left, { base: x, delta: y }, shift.target))
        .to eq(DifferentialClassMethods.shift(x, delta: y))
      expect(IrEvaluator.evaluate(diff.obligations.first.claim.left, { minuend: x, subtrahend: y }, diff.target))
        .to eq(DifferentialClassMethods.difference(subtrahend: x, minuend: y))
    end
    values.each do |x|
      expect(IrEvaluator.evaluate(clamp.obligations.first.claim.left, { value: x }, clamp.target))
        .to eq(DifferentialModuleFunctions.clamp_nonneg(value: x))
    end
  end
end

RSpec.describe "Lean Ruby semantics", :lean do
  include LeanToolchain::Helpers

  let(:root) { File.expand_path("..", __dir__) }
  let(:values) { [-(2**100), -(2**63), -1, 0, 1, (2**63) - 1, 2**100] }

  def cases
    unary = values.flat_map { |x| [["abs (#{x})", x.abs], ["neg (#{x})", -x]] }
    operators = { add: :+, sub: :-, mul: :*, lt: :<, le: :<=, gt: :>, ge: :>=, equal: :==, unequal: :!= }
    unary + values.product(values).flat_map do |x, y|
      operators.map { |name, op| ["#{name} (#{x}) (#{y})", x.public_send(op, y)] }
    end
  end

  # Lean prints each `#eval` on its own line, like Ruby's to_s for these values.
  def agrees_with_ruby(cases)
    require_lean!

    run_lake("build", "--wfail")
    expressions, results = cases.transpose
    source = ["import RSpecLean.Ruby.Semantics", "open RSpecLean.Ruby"]
    source.concat(expressions.map { |expression| "#eval #{expression}" })
    actual = run_lake("env", "lean", "--stdin", input: source.join("\n"))
    expect(actual.lines(chomp: true)).to eq(results.map(&:to_s))
  end

  # Finite agreement is evidence, not a proof of semantic preservation.
  it "agrees with Ruby on boundary values" do
    agrees_with_ruby(cases)
  end

  it "agrees with Ruby on division, modulo, min, max, clamp, between? and integer predicates" do
    dividends = [-(2**100), -(2**63), -7, -6, -2, -1, 0, 1, 2, 6, 7, (2**63) - 1, 2**100]
    divisors = [-(2**63), -7, -3, -2, -1, 1, 2, 3, 7, (2**63) - 1]
    div_cases = dividends.product(divisors).flat_map do |x, y|
      [
        ["div (#{x}) (#{y})", x / y],
        ["mod (#{x}) (#{y})", x % y],
        ["div (#{x}) (#{y})", x.div(y)],
        ["mod (#{x}) (#{y})", x.modulo(y)]
      ]
    end
    min_max_cases = [-7, -1, 0, 1, 7].product([-7, -1, 0, 1, 7]).flat_map do |x, y|
      [["intMin (#{x}) (#{y})", [x, y].min], ["intMax (#{x}) (#{y})", [x, y].max]]
    end
    range_cases = [-5, 0, 5, 10, 15].product([-2, 0, 10]).product([-2, 0, 10]).flat_map do |(x, lo), hi|
      list = [["between (#{x}) (#{lo}) (#{hi})", x.between?(lo, hi)]]
      list << ["clamp (#{x}) (#{lo}) (#{hi})", x.clamp(lo, hi)] if lo <= hi
      list
    end
    pred_cases = dividends.flat_map do |x|
      [
        ["isZero (#{x})", x.zero?], ["isPositive (#{x})", x.positive?],
        ["isNegative (#{x})", x.negative?], ["isEven (#{x})", x.even?],
        ["isOdd (#{x})", x.odd?]
      ]
    end
    agrees_with_ruby(div_cases + min_max_cases + range_cases + pred_cases)
  end

  it "agrees with Ruby on array boundary inputs" do
    agrees_with_ruby(ArrayCases.all)
  end
end

RSpec.describe "Lean generated definitions semantics", :lean do
  include LeanToolchain::Helpers

  let(:root) { File.expand_path("..", __dir__) }
  let(:values) { [-(2**100), -(2**63), -1, 0, 1, (2**63) - 1, 2**100] }

  it "agrees with Ruby for generated Lean definitions of class, module_function, and keyword methods" do
    require_lean!

    run_lake("build", "--wfail")
    evals = values.product(values).flat_map do |x, y|
      [["fn_shift (#{x}) (#{y})", DifferentialClassMethods.shift(x, delta: y)],
       ["fn_difference (#{x}) (#{y})", DifferentialClassMethods.difference(subtrahend: y, minuend: x)]]
    end + values.map do |x|
      ["fn_x_636c616d705f6e6f6e6e6567 (#{x})", DifferentialModuleFunctions.clamp_nonneg(value: x)]
    end
    expressions, expected = evals.transpose
    source = ["import RSpecLean.Ruby.Semantics", *IrEvaluator.generated_definitions,
              *expressions.map { |expr| "#eval #{expr}" }].join("\n")
    actual = run_lake("env", "lean", "--stdin", input: source)
    expect(actual.lines(chomp: true)).to eq(expected.map(&:to_s))
  end
end

require_relative "fixtures/integration/calculators"

RSpec.describe "Generated optional String semantics", :lean do
  include LeanToolchain::Helpers

  let(:root) { File.expand_path("..", __dir__) }

  def label_source
    path = File.join(__dir__, "fixtures/integration/rspec_proofs.rb")
    line = File.readlines(path).index { |text| text.include?("prove :format,") } + 1
    params = { text: String, enabled: RSpecLean::Boolean }
    spec = RSpecLean::Specification.new(Label, :format, params, proc {}, :rspec, [path, line])
    theorem = RSpecLean::Analyzer::Validator.new.validate(spec)
    RSpecLean::Generator::TheoremGenerator.new.generate(theorem)
  end

  it "agrees with Ruby on empty, escaped and multi-codepoint inputs in both branches" do
    require_lean!
    run_lake("build", "--wfail")
    inputs = ["", "é", "e\u0301", "🙂", "\0\n\"\\", "#exit"].product([true, false])
    checks = inputs.map do |text, enabled|
      result = Label.new.format(text, enabled)
      expected = result.nil? ? "none" : "some #{result.codepoints}"
      "example : fn_format #{text.codepoints} #{enabled} = #{expected} := by decide"
    end
    run_lake("env", "lean", "--stdin", input: [label_source, *checks].join("\n"))
  end
end
