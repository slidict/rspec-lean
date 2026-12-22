# frozen_string_literal: true

require_relative "support/lean_toolchain"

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

  # Finite agreement is evidence, not a proof of semantic preservation.
  it "agrees with Ruby on boundary values" do
    require_lean!

    run_lake("build", "--wfail")
    expressions, results = cases.transpose
    source = ["import RSpecLean.Ruby.Semantics", "open RSpecLean.Ruby"]
    source.concat(expressions.map { |expression| "#eval #{expression}" })
    actual = run_lake("env", "lean", "--stdin", input: source.join("\n"))
    expect(actual.lines(chomp: true)).to eq(results.map(&:to_s))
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
