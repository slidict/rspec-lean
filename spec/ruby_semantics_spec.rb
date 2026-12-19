# frozen_string_literal: true

require "open3"

RSpec.describe "Lean Ruby semantics" do
  let(:root) { File.expand_path("..", __dir__) }
  let(:values) { [-(2**100), -(2**63), -1, 0, 1, (2**63) - 1, 2**100] }

  def cases
    unary = values.flat_map { |x| [["abs (#{x})", x.abs], ["neg (#{x})", -x]] }
    operators = { add: :+, sub: :-, mul: :*, lt: :<, le: :<=, gt: :>, ge: :>=, equal: :==, unequal: :!= }
    unary + values.product(values).flat_map do |x, y|
      operators.map { |name, op| ["#{name} (#{x}) (#{y})", x.public_send(op, y)] }
    end
  end

  def run_lake(*args, input: "")
    output, errors, status = Open3.capture3("lake", *args, chdir: root, stdin_data: input)
    expect(status).to be_success, output + errors
    output
  end

  # Finite agreement is evidence, not a proof of semantic preservation.
  it "agrees with Ruby on boundary values" do
    paths = ENV.fetch("PATH").split(File::PATH_SEPARATOR)
    skip "Lean is not on PATH" unless paths.any? { |dir| File.executable?(File.join(dir, "lean")) }

    run_lake("build")
    expressions, results = cases.transpose
    source = ["import RSpecLean.Ruby.Semantics", "open RSpecLean.Ruby"]
    source.concat(expressions.map { |expression| "#eval #{expression}" })
    actual = run_lake("env", "lean", "--stdin", input: source.join("\n"))
    expect(actual.lines(chomp: true)).to eq(results.map(&:to_s))
  end
end
