# frozen_string_literal: true

require_relative "support/lean_toolchain"
require_relative "support/array_cases"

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

  it "agrees with Ruby on array boundary inputs" do
    agrees_with_ruby(ArrayCases.all)
  end
end
