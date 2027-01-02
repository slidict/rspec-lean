# frozen_string_literal: true

require "spec_helper"
require "tempfile"
require_relative "../support/distance"
require_relative "../support/sample_lists"
require_relative "../fixtures/integration/calculators"

RSpec.describe RSpecLean::Counterexample::Candidates do
  include_context "distance"

  it "includes small integers plus literals from code and conditions and their neighbors" do
    # `wrong` uses literal 100 in the target body; add a condition literal 500 too.
    guard = binary(:!=, a, ir::Literal.new(value: 500))
    custom = theorem.with(target: target.with(body: wrong), obligations: [item.with(guard:)])
    values = described_class.new(custom).values_for(ir::INTEGER)

    expect(values).to include(0, 1, -1, 2, -2, 99, 100, 101, 499, 500, 501)
  end

  it "tries the literals of a condition even when the method has many literals" do
    body = (1..40).reduce(a) do |rest, index|
      ir::Conditional.new(condition: binary(:==, a, ir::Literal.new(value: index * 100)),
                          consequent: ir::Literal.new(value: 0), alternative: rest)
    end
    guard = binary(:==, a, ir::Literal.new(value: 7777))
    claim = binary(:==, item.claim.left, ir::Literal.new(value: 0))
    custom = theorem.with(target: target.with(body:), obligations: [item.with(claim:, guard:)])
    outcome = RSpecLean::Counterexample::Search.new(time_limit: 5).call(custom)

    expect(outcome.candidate.inputs).to include(a: 7777)
    expect(outcome.candidate.left).to eq(7777)
  end

  it "includes empty string, extracted string literals, and fresh strings not in the code" do
    text = ir::Variable.new(name: :text, type: ir::STRING)
    param = ir::Parameter.new(name: :text, type: ir::STRING)
    body = ir::Conditional.new(
      condition: binary(:==, text, ir::Literal.new(value: "admin")),
      consequent: ir::Literal.new(value: "a"),
      alternative: ir::Literal.new(value: "b")
    )
    fn = ir::Function.new(name: :role, parameters: [param], body:)
    claim = binary(:==, ir::Call.new(name: :role, arguments: [text], type: ir::STRING), ir::Literal.new(value: "a"))
    str_theorem = ir::Theorem.new(target: fn, parameters: [param], bindings: [],
                                  obligations: [ir::Obligation.new(claim:)])
    values = described_class.new(str_theorem).values_for(ir::STRING)

    expect(values).to include("", "admin", "a", "b")
    expect(values.any? { |str| !["", "admin", "a", "b"].include?(str) }).to be(true)
  end

  it "produces booleans and small plus extracted integer arrays" do
    xs = ir::Variable.new(name: :xs, type: ir::INTEGER_ARRAY)
    param = ir::Parameter.new(name: :xs, type: ir::INTEGER_ARRAY)
    lit = ir::ArrayLiteral.new(elements: [ir::Literal.new(value: 7), ir::Literal.new(value: 8)])
    fn = ir::Function.new(name: :id, parameters: [param], body: xs)
    claim = binary(:==, ir::Call.new(name: :id, arguments: [xs], type: ir::INTEGER_ARRAY), lit)
    arr_theorem = ir::Theorem.new(target: fn, parameters: [param], bindings: [],
                                  obligations: [ir::Obligation.new(claim:)])
    candidates = described_class.new(arr_theorem)

    expect(candidates.values_for(ir::BOOLEAN)).to eq([false, true])
    expect(candidates.values_for(ir::INTEGER_ARRAY)).to include([], [0], [1], [-1], [1, 2], [7, 8])
  end
end

RSpec.describe RSpecLean::Counterexample::Search do
  include_context "distance"
  include ArrayProofs

  def validate_fixture(klass, name, params, body, kind: :instance)
    decls = params.map do |key, type|
      label = type.is_a?(Array) ? "[Integer]" : (type == RSpecLean::Boolean ? "RSpecLean::Boolean" : type.name)
      "#{key}: #{label}"
    end.join(", ")
    selector = kind == :singleton ? %(".#{name}") : ":#{name}"
    Tempfile.create do |file|
      file.write("prove #{selector}, #{decls} do |#{params.keys.join(', ')}|\n#{body}\nend\n")
      file.flush
      spec = RSpecLean::Specification.new(klass, name, params, proc { raise "block ran" },
                                          :rspec, [file.path, 1], kind)
      RSpecLean::Analyzer::Validator.new.validate(spec)
    end
  end

  it "finds counterexamples for integers, literals+neighbors, strings, booleans, and arrays" do
    off_by_one = validate_fixture(OffByOneCalculator, :increment, { a: Integer },
                                  "expect(subject.increment(a)).to eq(a + 1)")
    result = described_class.new.call(off_by_one)
    expect(result.candidate.inputs).to eq(a: 0)
    expect([result.candidate.left, result.candidate.right, result.candidate.operator]).to eq([2, 1, :==])

    trapped = validate_fixture(TrappedDistance, :distance, { a: Integer, b: Integer },
                               "expect(subject.distance(a, b)).to eq((a - b).abs)")
    trap_result = described_class.new.call(trapped)
    expect(trap_result.candidate.inputs).to eq(a: 1_000_000, b: 0)
    expect([trap_result.candidate.left, trap_result.candidate.right]).to eq([0, 1_000_000])

    wrong_neighbor = described_class.new.call(theorem.with(target: target.with(body: wrong)))
    expect(wrong_neighbor.candidate).not_to be_nil
    expect(wrong_neighbor.candidate.left).not_to eq(wrong_neighbor.candidate.right)

    flag = validate_fixture(Label, :flag, { enabled: RSpecLean::Boolean }, "expect(subject.flag(enabled)).to be_nil")
    flag_result = described_class.new.call(flag)
    expect(flag_result.candidate.inputs).to eq(enabled: true)
    expect([flag_result.candidate.left, flag_result.candidate.right]).to eq([false, nil])

    empty_trap = validate_fixture(EmptyTrapList, :total, { xs: [Integer] }, "expect(subject.total(xs)).to eq(xs.sum)")
    arr_result = described_class.new.call(empty_trap)
    expect(arr_result.candidate.inputs).to eq(xs: [])
    expect([arr_result.candidate.left, arr_result.candidate.right]).to eq([1, 0])
  end

  it "does not count combinations that fail a precondition guard" do
    unreachable = theorem.with(obligations: [item.with(guard: binary(:>, a, a))])
    outcome = described_class.new.call(unreachable)
    expect(outcome.candidate).to be_nil
    expect(outcome.checked).to eq(0)

    positive_only = theorem.with(obligations: [item.with(guard: binary(:>, a, ir::Literal.new(value: 0)))])
    unconditional = described_class.new.call(theorem)
    guarded = described_class.new.call(positive_only)
    expect(guarded.candidate).to be_nil
    expect(guarded.checked).to be > 0
    expect(guarded.checked).to be < unconditional.checked
  end

  it "enforces max_checks, max_attempts, and time_limit bounds" do
    by_checks = described_class.new(max_checks: 5, max_attempts: 100, time_limit: 5.0).call(theorem)
    expect(by_checks.candidate).to be_nil
    expect(by_checks.checked).to eq(5)

    by_attempts = described_class.new(max_checks: 100, max_attempts: 3, time_limit: 5.0).call(theorem)
    expect(by_attempts.candidate).to be_nil
    expect(by_attempts.checked).to eq(3)

    by_time = described_class.new(max_checks: 10_000, max_attempts: 10_000, time_limit: 0.0).call(theorem)
    expect(by_time.candidate).to be_nil
    expect(by_time.checked).to eq(0)
  end

  it "skips RangeError from overflowing fetch indexes instead of reporting a bogus counterexample" do
    overflow = RbConfig::LIMITS.fetch("LONG_MAX") + 1
    at_theorem = proof(:at, "expect(subject.at([], #{overflow})).to eq(0)")
    outcome = described_class.new.call(at_theorem)
    expect(outcome.candidate).to be_nil
  end

  it "never invokes user target methods or instantiates target classes during search" do
    off_by_one = validate_fixture(OffByOneCalculator, :increment, { a: Integer },
                                  "expect(subject.increment(a)).to eq(a + 1)")
    valid = validate_fixture(IntegrationCalculator, :distance, { a: Integer, b: Integer },
                             "expect(subject.distance(a, b)).to eq((a - b).abs)")
    singleton = validate_fixture(
      WrongKeywordCalculator, :difference, { minuend: Integer, subtrahend: Integer },
      "expect(described_class.difference(minuend:, subtrahend:)).to eq(subtrahend - minuend)",
      kind: :singleton
    )

    calls = []
    targets = [OffByOneCalculator, IntegrationCalculator, WrongKeywordCalculator]
    ruby_trace = TracePoint.new(:call) do |tp|
      calls << [tp.defined_class, tp.method_id] if targets.any? { |k| tp.defined_class == k || tp.self == k }
    end
    alloc_trace = TracePoint.new(:c_call) do |tp|
      calls << [tp.self, :new] if tp.method_id == :new && targets.include?(tp.self)
    end

    ruby_trace.enable do
      alloc_trace.enable do
        expect(described_class.new.call(off_by_one).candidate).not_to be_nil
        expect(described_class.new.call(valid).candidate).to be_nil
        expect(described_class.new.call(singleton).candidate).not_to be_nil
      end
    end

    expect(calls).to be_empty
  end
end

RSpec.describe RSpecLean::Counterexample::Search, "incomplete assignments" do
  include ArrayProofs

  it "stops during a single evaluation and discards the unfinished assignment" do
    theorem = proof(:total, "expect([1, 2, 3].count { |i| i > 0 }).to eq(0)")
    search = described_class.new(time_limit: 1)
    # The first element takes the remainder of the budget.
    expired = false
    allow(search).to receive(:monotonic_now) { expired ? 2 : 0 }
    body = theorem.obligations.first.claim.left.body
    allow(body.class).to receive(:===).and_wrap_original do |original, expr|
      expired = true if expr.equal?(body)
      original.call(expr)
    end
    outcome = search.call(theorem)
    expect([outcome.checked, outcome.candidate]).to eq([0, nil])
  end
end

RSpec.describe RSpecLean::Counterexample::Search, "fetch in a proof block" do
  include ArrayProofs

  it "skips an assignment if an earlier condition or claim would raise before the failing assertion" do
    overflow = "[].fetch(#{RbConfig::LIMITS.fetch('LONG_MAX') + 1}, 0)"
    ["if #{overflow} > 0\nend", "expect(#{overflow}).to eq(0)"].each do |first|
      theorem = proof(:total, "#{first}\nexpect(subject.total(xs)).to eq(1)")
      outcome = described_class.new.call(theorem)
      expect([outcome.checked, outcome.candidate]).to eq([0, nil])
    end
  end

  it "respects short-circuiting in nested conditions" do
    overflow = "[].fetch(#{RbConfig::LIMITS.fetch('LONG_MAX') + 1}, 0)"
    theorem = proof(:total, "if !xs.empty?\nif #{overflow} > 0\nend\nend\nexpect(subject.total(xs)).to eq(1)")
    expect(described_class.new.call(theorem).candidate.inputs).to eq(xs: [])
  end
end

RSpec.describe RSpecLean::Counterexample::Search, "growth during search" do
  include ArrayProofs

  it "skips oversized intermediate results without counting a partial evaluation" do
    doubling = (["ys = [1]"] + (["ys = ys + ys"] * 17)).join("\n")
    theorem = proof(:total, "#{doubling}\nexpect(ys.length).to eq(0)")
    outcome = described_class.new.call(theorem)
    expect([outcome.checked, outcome.candidate]).to eq([0, nil])
  end

  it "skips a failing input whose reported array repeats a large integer too often" do
    repeated = ->(number) { ["ys = [#{number}]", *(["ys = ys + ys"] * 10), "expect(ys).to eq([])"].join("\n") }
    large = described_class.new.call(proof(:total, repeated.call(2**1000)))
    expect([large.checked, large.candidate]).to eq([0, nil])

    small = described_class.new.call(proof(:total, repeated.call(1)))
    expect(small.candidate.left).to eq([1] * 1024)
  end
end
