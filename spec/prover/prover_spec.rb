# frozen_string_literal: true

require "rspec_lean/prover/runner"
require_relative "../support/lean_toolchain"

RSpec.shared_context "distance" do
  let(:ir) { RSpecLean::IR }
  let(:params) { %i[a b].map { |name| ir::Parameter.new(name:, type: :integer) } }
  let(:a) { ir::Variable.new(name: :a, type: :integer) }
  let(:b) { a.with(name: :b) }
  let(:difference) { binary(:-, a, b) }
  let(:absolute) { ir::Unary.new(operator: :abs, argument: difference) }
  let(:body) { absolute }
  let(:target) { ir::Function.new(name: :distance, parameters: params, body:) }
  let(:call) { ir::Call.new(name: :distance, arguments: [a, b], type: :integer) }
  let(:claim) { binary(:==, call, call.with(arguments: [b, a])) }
  let(:item) { ir::Obligation.new(claim:) }
  let(:theorem) { ir::Theorem.new(target:, parameters: params, bindings: [], obligations: [item]) }
  let(:wrong) do
    ir::Conditional.new(condition: binary(:>, difference, ir::Literal.new(value: 100)),
                        consequent: binary(:+, difference, ir::Literal.new(value: 1)), alternative: absolute)
  end

  def binary(operator, left, right)
    ir::Binary.new(operator:, left:, right:)
  end
end

RSpec.describe RSpecLean::Prover::Strategy do
  include_context "distance"

  it "unfolds calls for integer arithmetic" do
    expect(described_class.new(theorem).source).to include("Int.natAbs", "simp only [subject]", "omega")
  end

  it "splits conditionals" do
    expect(described_class.new(theorem.with(target: target.with(body: wrong))).source).to include("split")
  end

  it "encodes arbitrary symbols" do
    param = ir::Parameter.new(name: :"x\naxiom bad : False", type: :integer)
    expect(described_class.new(theorem.with(parameters: params + [param])).source).not_to include("axiom bad")
  end
end

RSpec.describe RSpecLean::Prover::Runner do
  include_context "distance"

  def simulate(script)
    Dir.mktmpdir do |dir|
      path = "#{dir}/lean"
      File.write(path, "#!/bin/sh\n#{script}", perm: 0o700)
      described_class.new(lean: path).run(theorem)
    end
  end

  it "distinguishes environment failures from located proof errors" do
    expect(simulate("echo 'no default toolchain' >&2; exit 1").outcome).to eq(:crashed)
    expect(simulate("echo 'Proof.lean:2:3: error: failed' >&2; exit 1").outcome).to eq(:not_proved)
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

RSpec.describe RSpecLean::Prover::Runner, "with Lean" do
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

  it "rejects a failing second obligation" do
    bad = item.with(claim: binary(:>, a, b))
    expect(described_class.new.run(theorem.with(obligations: [item, bad])).outcome).to eq(:not_proved)
  end

  it "rejects faults outside the representative inputs" do
    result = described_class.new.run(theorem.with(target: target.with(body: wrong)))
    expect(result.outcome).to eq(:not_proved), result.inspect
  end

  it "enforces the deadline" do
    expect(described_class.new(timeout: 0.0001).run(theorem).outcome).to eq(:timeout)
  end
end

RSpec.describe RSpecLean::Prover::Runner, "proof evidence" do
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

  it "checks guard reachability" do
    guarded = item.with(guard: binary(:>, a, ir::Literal.new(value: 0)))
    result = described_class.new.run(theorem.with(obligations: [guarded]))
    expect(result).to be_proved, result.inspect
  end

  it "rejects a real extra assumption" do
    source = "theorem claim0 : False := sorryAx False true\n#print axioms claim0"
    allow(RSpecLean::Prover::Strategy).to receive(:new).and_return(double(source:))
    expect(described_class.new.run(theorem).outcome).to eq(:forbidden)
  end
end

RSpec.describe RSpecLean::Prover::Runner, "process setup" do
  include_context "distance"

  it "starts a Windows group and kills only the child on timeout" do
    stub_const("File::ALT_SEPARATOR", "\\")
    runner = described_class.new(timeout: 0.001)
    expect(runner.send(:options, ".")).to include(new_pgroup: true)
    expect(runner.send(:options, ".")).not_to have_key(:pgroup)
    allow(Process).to receive(:wait2).with(123, Process::WNOHANG).and_return(nil)
    expect(Process).to receive(:kill).with("KILL", 123)
    expect(Process).to receive(:wait2).with(123).and_return([123, :killed])
    expect(runner.send(:wait, 123)).to eq([:killed, true])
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
    expect(described_class.new.send(:options, ".")).to include(rlimit_cpu: 2, rlimit_as: 2)
  end
end

RSpec.describe RSpecLean::Prover::Runner, "failure outcomes" do
  include_context "distance"

  it "rejects unsupported theorem parameters before spawning" do
    extra = ir::Parameter.new(name: :extra, type: ir.type_for(String))
    expect(Process).not_to receive(:spawn)
    expect(described_class.new.run(theorem.with(parameters: params + [extra])).outcome).to eq(:unsupported)
  end

  it "rejects unsupported function signatures" do
    param = params.first.with(type: ir.type_for(String))
    function = target.with(parameters: [param], body: a.with(type: param.type))
    simple = item.with(claim: binary(:==, a, a))
    expect(described_class.new.run(theorem.with(target: function, obligations: [simple])).outcome).to eq(:unsupported)
  end

  it "classifies spawn errors without losing diagnostics" do
    allow(Process).to receive(:spawn).and_raise(Errno::EACCES)
    expect(described_class.new.run(theorem).outcome).to eq(:lean_unavailable)
    allow(Process).to receive(:spawn).and_raise(Errno::EPERM)
    result = described_class.new.run(theorem)
    expect(result.outcome).to eq(:crashed)
    expect(result.stderr).not_to be_empty
  end
end

RSpec.describe RSpecLean::Prover::Runner, "lookup" do
  include_context "distance"

  it "distinguishes missing Lean" do
    original = ENV.fetch("PATH")
    ENV["PATH"] = "/nonexistent"
    expect(described_class.new.run(theorem).outcome).to eq(:lean_unavailable)
  ensure
    ENV["PATH"] = original
  end
end
