# frozen_string_literal: true

require "rspec_lean/prover/runner"
require_relative "../support/distance"
require_relative "../support/lean_toolchain"

RSpec.describe RSpecLean::Prover::Strategy do
  include_context "distance"

  it "unfolds calls for integer arithmetic" do
    expect(described_class.new(theorem).source).to include("Int.natAbs", "simp only [subject]", "omega")
  end

  it "splits conditionals" do
    expect(described_class.new(theorem.with(target: target.with(body: wrong))).source).to include("split")
  end

  it "locates each generated proof from its by to its axiom report" do
    source = described_class.new(theorem).source
    spans = described_class.proof_spans(source)
    lines = source.lines
    expect(spans.size).to eq(1)
    (line, column), last = spans.first
    expect(lines[line - 1][column, 2]).to eq("by")
    expect(lines[last]).to start_with("#print axioms claim0")
    expect(described_class.within_proofs?(source, [[line, column], [last, 0]])).to be(true)
    expect(described_class.within_proofs?(source, [[1, 0]])).to be(false)
    expect(described_class.within_proofs?(source, [[line, column - 1]])).to be(false)
  end

  it "encodes arbitrary symbols" do
    param = ir::Parameter.new(name: :"x\naxiom bad : False", type: :integer)
    expect(described_class.new(theorem.with(parameters: params + [param])).source).not_to include("axiom bad")
  end
end

RSpec.describe RSpecLean::Prover::Strategy, "guard witnesses" do
  include_context "distance"

  it "tries independent witnesses from the same three values" do
    guard = binary(:>, a, binary(:+, b, ir::Literal.new(value: 1)))
    source = described_class.new(theorem.with(obligations: [item.with(guard:)])).source
    witnesses = source.scan(/refine ⟨(-?\d+), (-?\d+), \?_⟩/).map { |pair| pair.map(&:to_i) }

    expect(witnesses).to match_array([0, 1, -1].repeated_permutation(2).to_a)
    expect(witnesses).to include([1, -1])
  end

  it "varies every parameter in mixed tuples and caps the search for larger signatures" do
    extra = (1..8).map { |i| ir::Parameter.new(name: :"extra#{i}", type: :integer) }
    guard = binary(:>, a, b)
    source = described_class.new(theorem.with(parameters: params + extra, obligations: [item.with(guard:)])).source
    witnesses = source.scan(/refine ⟨(.+), \?_⟩/).flatten.map { |tuple| tuple.split(", ") }
    mixed = witnesses.reject { |tuple| tuple.uniq.one? }

    expect(witnesses.size).to be <= 30
    expect(mixed).not_to be_empty
    expect(mixed.transpose.map(&:uniq)).to all(contain_exactly("0", "1", "-1"))
  end

  it "keeps every small combination when an integer literal in the guard adds candidates" do
    flag = ir::Parameter.new(name: :flag, type: :boolean)
    extra = ir::Parameter.new(name: :extra, type: :integer)
    guard = binary(:<, a, ir::Literal.new(value: 10))
    small = %w[false true].product(*Array.new(3) { [0, 1, -1] })

    tuples = RSpecLean::Prover::GuardWitnesses.tuples([flag, *params, extra], [guard])

    expect(tuples).to include(*small)
    expect(tuples.flatten).to include(10)
  end
end

RSpec.describe RSpecLean::Prover::Runner do
  include_context "distance"

  def simulate(script)
    Dir.mktmpdir do |dir|
      path = "#{dir}/lean"
      File.write(path, "#!/bin/sh\n[ \"$2\" = Warmup.lean ] && exit 0\n#{script}", perm: 0o700)
      described_class.new(lean: path).run(theorem)
    end
  end

  it "distinguishes environment failures from located proof errors" do
    ((first, column),), = RSpecLean::Prover::Strategy.proof_spans(RSpecLean::Prover::Strategy.new(theorem).source)
    expect(simulate("echo 'no default toolchain' >&2; exit 1").outcome).to eq(:crashed)
    expect(simulate("echo 'Proof.lean:#{first + 1}:2: error: failed' >&2; exit 1").outcome).to eq(:not_proved)
    expect(simulate("echo 'Proof.lean:#{first}:#{column}: error: unsolved goals'; exit 1").outcome).to eq(:not_proved)
  end

  it "reports abnormal termination" do
    expect(simulate("kill -TERM $$").outcome).to eq(:crashed)
  end

  it "rejects forbidden diagnostics and incomplete reports" do
    expect(simulate("echo \"declaration uses 'sorry'\" >&2").outcome).to eq(:forbidden)
    expect(simulate("echo \"'claim0' depends on axioms: [bad]\"").outcome).to eq(:forbidden)
    expect(simulate("exit 0").outcome).to eq(:forbidden)
  end
end

RSpec.describe RSpecLean::Prover::Runner, "error locations" do
  include_context "distance"

  def simulate(script)
    Dir.mktmpdir do |dir|
      path = "#{dir}/lean"
      File.write(path, "#!/bin/sh\n[ \"$2\" = Warmup.lean ] && exit 0\n#{script}", perm: 0o700)
      described_class.new(lean: path).run(theorem)
    end
  end

  it "reports errors outside the generated proofs as crashes" do
    import = "echo 'Proof.lean:1:0: error: unknown module prefix Init' >&2; exit 1"
    expect(simulate(import).outcome).to eq(:crashed)
    expect(simulate("echo 'Proof.lean:2:3: error: failed' >&2; exit 1").outcome).to eq(:crashed)
    mixed = "echo 'Proof.lean:5:2: error: failed'; echo 'Proof.lean:1:0: error: bad import'; exit 1"
    expect(simulate(mixed).outcome).to eq(:crashed)
  end

  it "never turns a broken installation into a counterexample" do
    bad = binary(:==, ir::Literal.new(value: 1), ir::Literal.new(value: 2))
    closed = theorem.with(parameters: [], obligations: [item.with(claim: bad)])
    Dir.mktmpdir do |dir|
      File.write("#{dir}/lean", "#!/bin/sh\necho 'Proof.lean:1:0: error: object file missing'\nexit 1", perm: 0o700)
      expect(described_class.new(lean: "#{dir}/lean").run(closed).outcome).to eq(:crashed)
    end
  end
end

RSpec.describe RSpecLean::Prover::Runner, "with Lean", :lean do
  include_context "distance"

  include LeanToolchain::Helpers

  # Skips without Lean, and fails instead when RSPEC_LEAN_REQUIRE_LEAN=1.
  before { require_lean! }

  it "proves symmetry" do
    result = described_class.new.run(theorem)
    expect(result).to be_proved, result.inspect
  end

  it "proves a conditional implementation" do
    branch = wrong.with(condition: binary(:>, a, b), consequent: difference, alternative: binary(:-, b, a))
    result = described_class.new.run(theorem.with(target: target.with(body: branch)))
    expect(result).to be_proved, result.inspect
  end

  it "rejects a failing second obligation with a counterexample" do
    bad = item.with(claim: binary(:>, a, b))
    result = described_class.new.run(theorem.with(obligations: [item, bad]))
    expect(result.outcome).to eq(:counterexample)
    expect(result.counterexample).to eq(a: 0, b: 0)
  end

  it "finds faults outside the representative inputs via extracted literals and neighbors" do
    result = described_class.new.run(theorem.with(target: target.with(body: wrong)))
    expect(result.outcome).to eq(:counterexample), result.inspect
    expect(result.counterexample).not_to be_empty
  end

  it "enforces the deadline" do
    expect(described_class.new(timeout: 0.0001).run(theorem).outcome).to eq(:timeout)
  end
end

RSpec.describe RSpecLean::Prover::Runner, "proof evidence", :lean do
  include_context "distance"

  include LeanToolchain::Helpers

  # Skips without Lean, and fails instead when RSPEC_LEAN_REQUIRE_LEAN=1.
  before { require_lean! }

  it "checks a concrete closed comparison" do
    bad = binary(:==, ir::Literal.new(value: 1), ir::Literal.new(value: 2))
    result = described_class.new.run(theorem.with(parameters: [], obligations: [item.with(claim: bad)]))
    expect(result.outcome).to eq(:counterexample)
    expect(result.counterexample).to eq({})
  end

  it "keeps Lean's refutation of a false literal comparison in the reported result" do
    [[1, 2], %w[a b], [true, false]].each do |left, right|
      bad = binary(:==, ir::Literal.new(value: left), ir::Literal.new(value: right))
      outcome = described_class.new.run(theorem.with(parameters: [], obligations: [item.with(claim: bad)]))
      expect(RSpecLean::Verifier.interpret(outcome, nil)).to be_counterexample, outcome.inspect
    end
  end

  def guarded(parameters, guard, body: guard, bindings: [])
    function = target.with(parameters:, body:)
    ir::Theorem.new(function, parameters, bindings, [ir::Obligation.new(ir::Literal.new(true), guard)])
  end

  it "finds witnesses for a third literal, no literal, a literal behind a local and mixed Booleans" do
    text = ir::Variable.new(:text, :string)
    same = ->(value) { binary(:==, text, ir::Literal.new(value)) }
    third = %w[x y].map { |value| ir::Unary.new(:!, same.call(value)) }.push(same.call("z"))
                   .reduce { |left, right| binary(:"&&", left, right) }
    none = ["", "a", "b"].map { |value| ir::Unary.new(:!, same.call(value)) }
                         .reduce { |left, right| binary(:"&&", left, right) }
    flags = %i[a b c d].map { |name| ir::Variable.new(name, :boolean) }
    mixed = [*flags.take(2), *flags.drop(2).map { |flag| ir::Unary.new(:!, flag) }]
            .reduce { |left, right| binary(:"&&", left, right) }
    string = [ir::Parameter.new(:text, :string)]
    local = ir::Binding.new(:flag, same.call("hello"))
    [guarded(string, third), guarded(string, none),
     guarded(string, ir::Variable.new(:flag, :boolean), body: ir::Literal.new(true), bindings: [local]),
     guarded(string, ir::Call.new(target.name, [text], :boolean), body: same.call("admin")),
     guarded(flags.map { |flag| ir::Parameter.new(flag.name, :boolean) }, mixed)].each do |theorem|
      result = described_class.new.run(theorem)
      expect(result).to be_proved, result.inspect
    end
  end

  it "proves a claim for each of twelve guarded returns within the default time limit" do
    text = ir::Variable.new(:text, :string)
    keys = (1..12).to_h { |i| ["k#{i}", "h#{i}"] }
    body = keys.to_a.reverse.reduce(ir::Literal.new(nil)) do |rest, (key, value)|
      ir::Conditional.new(binary(:==, text, ir::Literal.new(key)), ir::Literal.new(value), rest)
    end
    params = [ir::Parameter.new(:text, :string)]
    claims = keys.map do |key, value|
      call = ir::Call.new(target.name, [text], body.type)
      ir::Obligation.new(binary(:==, call, ir::Literal.new(value)), binary(:==, text, ir::Literal.new(key)))
    end
    result = described_class.new.run(ir::Theorem.new(target.with(parameters: params, body:), params, [], claims))
    expect(result).to be_proved, result.inspect
  end

  it "proves a claim about a String literal of a few hundred characters" do
    text = ir::Variable.new(:text, :string)
    guard = binary(:==, text, ir::Literal.new("abcdefghij" * 50))
    result = described_class.new.run(guarded([ir::Parameter.new(:text, :string)], guard))
    expect(result).to be_proved, result.inspect
  end

  it "rejects a real extra assumption" do
    source = "theorem claim0 : False := sorryAx False true\n#print axioms claim0"
    allow(RSpecLean::Prover::Strategy).to receive(:new).and_return(double(source:))
    expect(described_class.new.run(theorem).outcome).to eq(:forbidden)
  end
end

RSpec.describe RSpecLean::Prover::Runner, "guard reachability", :lean do
  include_context "distance"
  include LeanToolchain::Helpers

  before { require_lean! }

  it "checks guard reachability" do
    guarded = item.with(guard: binary(:>, a, b))
    result = described_class.new.run(theorem.with(obligations: [guarded]))
    expect(result).to be_proved, result.inspect
  end

  it "proves a guard that needs different values for two late parameters" do
    extra = %i[c d e].map { |name| ir::Parameter.new(name:, type: :integer) }
    d, e = extra.last(2).map { |param| ir::Variable.new(name: param.name, type: param.type) }
    guarded = item.with(guard: binary(:>, d, e))
    result = described_class.new.run(theorem.with(parameters: params + extra, obligations: [guarded]))

    expect(result).to be_proved, result.inspect
  end

  it "leaves unreachable guards unproved and refutes false guarded claims" do
    unreachable = item.with(guard: binary(:>, a, a))
    false_claim = item.with(guard: binary(:>, a, b), claim: binary(:<, a, b))
    unreachable_result = described_class.new.run(theorem.with(obligations: [unreachable]))
    expect(unreachable_result.outcome).to eq(:not_proved)
    expect(unreachable_result.checked).to eq(0)

    false_result = described_class.new.run(theorem.with(obligations: [false_claim]))
    expect(false_result.outcome).to eq(:counterexample)
    expect(false_result.counterexample[:a]).to be > false_result.counterexample[:b]
  end
end

RSpec.describe RSpecLean::Prover::Runner, "process setup" do
  include_context "distance"

  it "starts a Windows group" do
    stub_const("File::ALT_SEPARATOR", "\\")
    runner = described_class.new(timeout: 0.001)
    expect(runner.send(:options, ".")).to include(new_pgroup: true)
    expect(runner.send(:options, ".")).not_to have_key(:pgroup)
  end

  it "resolves a relative executable before changing directories" do
    Dir.mktmpdir(nil, ".") do |dir|
      path = "#{dir}/lean"
      File.write(path, "#!/bin/sh\nexit 2", perm: 0o700)
      expect(described_class.new(lean: path).run(theorem).status.exitstatus).to eq(2)
    end
  end

  it "caps resource limits at the existing hard limits" do
    skip "resource limits unavailable" unless defined?(Process::RLIMIT_CPU) && defined?(Process::RLIMIT_AS)

    allow(Process).to receive(:getrlimit).and_return([1, 2])
    expected = { rlimit_cpu: 2, rlimit_as: 2 }
    expected[:rlimit_fsize] = 2 if defined?(Process::RLIMIT_FSIZE)
    expect(described_class.new.send(:options, ".")).to include(expected)
  end
end

RSpec.describe RSpecLean::Prover::Runner, "failure outcomes" do
  include_context "distance"

  it "rejects unsupported theorem parameters before spawning" do
    extra = ir::Parameter.new(name: :extra, type: ir.type_for(Float))
    expect(Process).not_to receive(:spawn)
    expect(described_class.new.run(theorem.with(parameters: params + [extra])).outcome).to eq(:unsupported)
  end

  it "rejects unsupported function signatures" do
    param = params.first.with(type: ir.type_for(Float))
    function = target.with(parameters: [param], body: a.with(type: param.type))
    simple = item.with(claim: binary(:==, a, a))
    expect(described_class.new.run(theorem.with(target: function, obligations: [simple])).outcome).to eq(:unsupported)
  end

  it "classifies spawn errors without losing diagnostics" do
    allow(Process).to receive(:spawn).and_raise(Errno::EACCES)
    expect(described_class.new(auto_download: false).run(theorem).outcome).to eq(:lean_unavailable)
    allow(Process).to receive(:spawn).and_raise(Errno::EPERM)
    result = described_class.new(auto_download: false).run(theorem)
    expect(result.outcome).to eq(:crashed)
    expect(result.stderr).not_to be_empty
  end
end

RSpec.describe RSpecLean::Prover::Runner, "lookup" do
  include_context "distance"

  it "distinguishes missing Lean when offline or auto-download is disabled" do
    Dir.mktmpdir do |cache_dir|
      original = ENV.fetch("PATH")
      ENV["PATH"] = "/nonexistent"
      expect(described_class.new(auto_download: false, cache_dir:).run(theorem).outcome).to eq(:lean_unavailable)
    ensure
      ENV["PATH"] = original
    end
  end
end
