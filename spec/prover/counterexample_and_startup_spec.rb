# frozen_string_literal: true

require "spec_helper"
require "rspec_lean/prover/runner"
require_relative "../support/calculator"
require_relative "../support/distance"
require_relative "../support/fake_processes"
require_relative "../support/lean_toolchain"

RSpec.describe RSpecLean::Prover::Strategy, "counterexample source" do
  include_context "distance"

  it "emits concrete bindings and guarded/claim refutation proofs inside proof spans" do
    guard = binary(:>, a, b)
    bad = ir::Obligation.new(claim: binary(:<, a, b), guard:)
    guarded = theorem.with(obligations: [bad])
    candidate = RSpecLean::Counterexample::Candidate.new(
      inputs: { a: 1, b: 0 }, obligation_index: 0, obligation: bad, left: 1, right: 0, operator: :<
    )
    source = described_class.new(guarded).counterexample_source(candidate)

    expect(source).to include("theorem counterexample_guard", "#print axioms counterexample_guard",
                              "theorem counterexample_claim", "#print axioms counterexample_claim",
                              "(1 : Int)", "(0 : Int)")
    expect(described_class.proof_spans(source).size).to eq(2)
  end

  it "encodes strings, booleans, arrays, and arbitrary symbol names safely" do
    param = ir::Parameter.new(name: :"x\naxiom bad : False", type: :string)
    xs = ir::Parameter.new(name: :xs, type: :integer_array)
    flag = ir::Parameter.new(name: :flag, type: :boolean)
    body = ir::Literal.new(value: true)
    fn = ir::Function.new(name: :check, parameters: [param, xs, flag], body:)
    claim = binary(:==, ir::Call.new(name: :check,
                                     arguments: [ir::Variable.new(name: param.name, type: :string),
                                                 ir::Variable.new(name: :xs, type: :integer_array),
                                                 ir::Variable.new(name: :flag, type: :boolean)],
                                     type: :boolean), ir::Literal.new(value: false))
    obligation = ir::Obligation.new(claim:)
    custom = ir::Theorem.new(target: fn, parameters: [param, xs, flag], bindings: [], obligations: [obligation])
    candidate = RSpecLean::Counterexample::Candidate.new(
      inputs: { param.name => "sorry\n", xs: [-1, 2], flag: true },
      obligation_index: 0, obligation:, left: true, right: false, operator: :==
    )
    source = described_class.new(custom).counterexample_source(candidate)

    expect(source).not_to include("axiom bad")
    expect(source).not_to match(RSpecLean::Prover::Runner::FORBIDDEN)
    expect(source).to include("([(-1 : Int), (2 : Int)] : List Int)", "true")
  end
end

RSpec.describe RSpecLean::Prover::Runner, "counterexample confirmation and disagreement" do
  include_context "distance"
  include FakeProcesses

  let(:bad_obligation) do
    ir::Obligation.new(claim: binary(:>, a, b), location: ir::Location.new("spec/example_spec.rb", 12, 4))
  end
  let(:bad_theorem) { theorem.with(obligations: [bad_obligation]) }

  it "reports a counterexample only when Lean confirms the concrete refutation" do
    Dir.mktmpdir do |dir|
      lean = fake_lean(dir, <<~SH)
        if [ "$2" = "Warmup.lean" ]; then exit 0; fi
        echo "'counterexample_claim' does not depend on any axioms"
        exit 0
      SH
      prover_result = described_class.new(lean:).run(bad_theorem)
      expect(prover_result.outcome).to eq(:counterexample)
      expect(prover_result.counterexample).to eq(a: 0, b: 0)

      spec = RSpecLean::Specification.new(Calculator, :distance, { a: Integer, b: Integer }, proc {}, :rspec,
                                          ["spec/example_spec.rb", 10])
      verified = RSpecLean::Verifier.interpret(prover_result, spec)
      expect(verified).to be_counterexample
      expect(verified.counterexample).to eq(a: 0, b: 0)
      expect(verified.location).to eq(["spec/example_spec.rb", 12])
      formatted = RSpecLean::FailureFormatter.format(spec, verified)
      expect(formatted).to include("a=0, b=0", "left=0, right=0 (>)", "at spec/example_spec.rb:12")
    end
  end

  it "reports an error (never a counterexample) when IR evaluation and Lean disagree" do
    Dir.mktmpdir do |dir|
      strategy = RSpecLean::Prover::Strategy.new(bad_theorem)
      candidate = RSpecLean::Counterexample::Search.new.call(bad_theorem).candidate
      ce_source = strategy.counterexample_source(candidate)
      ((first_line, column),), = RSpecLean::Prover::Strategy.proof_spans(ce_source)

      lean = fake_lean(dir, <<~SH)
        if [ "$2" = "Warmup.lean" ]; then exit 0; fi
        echo "Proof.lean:#{first_line}:#{column}: error: tactic 'decide' failed" >&2
        exit 1
      SH
      prover_result = described_class.new(lean:).run(bad_theorem)
      expect(prover_result.outcome).to eq(:disagreement)
      expect(prover_result.counterexample).to be_nil

      spec = RSpecLean::Specification.new(Calculator, :distance, { a: Integer, b: Integer }, proc {}, :rspec,
                                          ["spec/example_spec.rb", 10])
      verified = RSpecLean::Verifier.interpret(prover_result, spec)
      expect(verified).to be_error
      expect(verified.reason).to eq(:counterexample_mismatch)
      expect(verified.message).to include("disagreed", "a=0, b=0")
    end
  end

  it "reports unproved, not a disagreement, when Lean reaches a limit while checking a candidate" do
    strategy = RSpecLean::Prover::Strategy.new(bad_theorem)
    candidate = RSpecLean::Counterexample::Search.new.call(bad_theorem).candidate
    ((line, column),), = RSpecLean::Prover::Strategy.proof_spans(strategy.counterexample_source(candidate))

    ["maximum recursion depth has been reached",
     "(deterministic) timeout at `whnf`, maximum number of heartbeats (200000) has been reached",
     "(kernel) deep recursion detected, use `set_option maxRecDepth <num>` to increase the limit",
     "(kernel) deterministic timeout",
     "(kernel) excessive memory consumption detected"].each do |error|
      Dir.mktmpdir do |dir|
        lean = fake_lean(dir, <<~SH)
          if [ "$2" = "Warmup.lean" ]; then exit 0; fi
          echo 'Proof.lean:#{line}:#{column}: error: #{error}'
          exit 1
        SH
        result = described_class.new(lean:).run(bad_theorem)
        expect(result.outcome).to eq(:not_proved)
        verified = RSpecLean::Verifier.interpret(result, nil)
        expect(verified).to be_unproved
        expect(verified.message).to include(error)
        expect(verified.message).not_to include("no counterexample found")
      end
    end
  end

  it "requires Lean to confirm the guard as well as the claim for a guarded counterexample" do
    guard = binary(:>, a, b)
    guarded_bad = ir::Obligation.new(claim: binary(:<, a, b), guard:,
                                     location: ir::Location.new("spec/guarded_spec.rb", 7, 2))
    guarded = theorem.with(obligations: [guarded_bad])
    spec = RSpecLean::Specification.new(Calculator, :distance, { a: Integer, b: Integer }, proc {}, :rspec,
                                        ["spec/guarded_spec.rb", 5])

    Dir.mktmpdir do |dir|
      lean = fake_lean(dir, <<~SH)
        if [ "$2" = "Warmup.lean" ]; then exit 0; fi
        echo "'counterexample_guard' does not depend on any axioms"
        echo "'counterexample_claim' does not depend on any axioms"
        exit 0
      SH
      prover_result = described_class.new(lean:).run(guarded)
      expect(prover_result.outcome).to eq(:counterexample)
      expect(prover_result.counterexample[:a]).to be > prover_result.counterexample[:b]

      verified = RSpecLean::Verifier.interpret(prover_result, spec)
      expect(verified).to be_counterexample
      expect(verified.location).to eq(["spec/guarded_spec.rb", 7])
    end

    # Without Lean's guard confirmation, Verifier.interpret refuses to report a counterexample.
    unconfirmed_guard = RSpecLean::Prover::Result.new(
      outcome: :counterexample, status: nil,
      stdout: "'counterexample_claim' does not depend on any axioms", stderr: "",
      counterexample: { a: 1, b: 0 }, detail: RSpecLean::Counterexample::Search.new.call(guarded).candidate
    )
    expect(RSpecLean::Verifier.interpret(unconfirmed_guard, spec)).to be_unproved
  end

  it "still reports lean_unavailable when Lean is missing even if IR finds a candidate" do
    result = described_class.new(lean: "/nonexistent/lean", auto_download: false).run(bad_theorem)
    expect(result.outcome).to eq(:lean_unavailable)
  end

  it "reports checked combinations clearly as unproved when no counterexample is found and Lean fails" do
    Dir.mktmpdir do |dir|
      source = RSpecLean::Prover::Strategy.new(theorem).source
      ((first_line, column),), = RSpecLean::Prover::Strategy.proof_spans(source)
      lean = fake_lean(dir, <<~SH)
        if [ "$2" = "Warmup.lean" ]; then exit 0; fi
        echo "Proof.lean:#{first_line}:#{column}: error: unsolved goals" >&2
        exit 1
      SH
      search = RSpecLean::Counterexample::Search.new(max_checks: 17)
      prover_result = described_class.new(lean:, search:).run(theorem)
      expect(prover_result.outcome).to eq(:not_proved)
      expect(prover_result.checked).to eq(17)

      spec = RSpecLean::Specification.new(Calculator, :distance, { a: Integer, b: Integer }, proc {}, :rspec,
                                          ["spec/example_spec.rb", 10])
      verified = RSpecLean::Verifier.interpret(prover_result, spec)
      expect(verified).to be_unproved
      expect(verified.message).to include("no counterexample found in 17 checked combinations (not proved)")
      formatted = RSpecLean::FailureFormatter.format(spec, verified)
      expect(formatted).to include("Verification unproved", "17 checked combinations", "not proved")
    end
  end
end

RSpec.describe RSpecLean::Prover::Runner, "startup timeout" do
  include_context "distance"
  include FakeProcesses

  it "does not time out when Lean's first startup is slower than the proof timeout" do
    Dir.mktmpdir do |dir|
      marker = "#{dir}/started"
      count_file = "#{dir}/count"
      lean = fake_lean(dir, <<~SH)
        count=0
        [ -f "#{count_file}" ] && count=$(cat "#{count_file}")
        count=$((count + 1))
        echo "$count" > "#{count_file}"
        if [ ! -f "#{marker}" ]; then
          touch "#{marker}"
          sleep 0.4
          exit 0
        fi
        echo "'claim0' does not depend on any axioms"
        exit 0
      SH

      first = described_class.new(lean:, timeout: 0.15, startup_timeout: 5).run(theorem)
      expect(first).to be_proved
      expect(File.read(count_file).to_i).to eq(2)

      # Subsequent run uses the warmed-up binary directly without another warmup.
      second = described_class.new(lean:, timeout: 0.15, startup_timeout: 5).run(theorem)
      expect(second).to be_proved
      expect(File.read(count_file).to_i).to eq(3)
    end
  end

  it "enforces startup_timeout when initial startup hangs" do
    Dir.mktmpdir do |dir|
      lean = fake_lean(dir, "exec sleep 5")
      result = described_class.new(lean:, timeout: 5, startup_timeout: 0.15).run(theorem)
      expect(result.outcome).to eq(:timeout)
      expect(result.stderr).to include("startup_timeout")
    end
  end

  it "still enforces the proof timeout when startup is fast and the proof itself is slow" do
    Dir.mktmpdir do |dir|
      lean = fake_lean(dir, <<~SH)
        if [ "$2" = "Warmup.lean" ]; then exit 0; fi
        exec sleep 5
      SH
      result = described_class.new(lean:, timeout: 0.15, startup_timeout: 5).run(theorem)
      expect(result.outcome).to eq(:timeout)
    end
  end

  it "validates startup_timeout and exposes it on Configuration" do
    config = RSpecLean::Configuration.new
    expect(config.startup_timeout).to eq(60)
    expect { described_class.new(startup_timeout: 0) }.to raise_error(ArgumentError, /startup_timeout/)
    expect { described_class.new(startup_timeout: -1) }.to raise_error(ArgumentError, /startup_timeout/)

    config.lean = "/nonexistent/lean"
    config.startup_timeout = 90
    allow(described_class).to receive(:new).and_call_original
    config.verifier.call(RSpecLean::Dsl::Specification.build(
                           target: Calculator, method_name: :increment, parameters: { a: Integer },
                           body: ->(a) { a + 1 }, syntax: :rspec, location: [__FILE__, __LINE__]
                         ))
    expect(described_class).to have_received(:new).with(hash_including(timeout: 10, startup_timeout: 90))
  end
end

RSpec.describe RSpecLean::Prover::Runner, "startup failures" do
  include_context "distance"
  include FakeProcesses

  it "returns startup failures with diagnostics and retries startup on the next run" do
    Dir.mktmpdir do |dir|
      lean = fake_lean(dir, <<~SH)
        if [ "$2" = "Warmup.lean" ]; then
          if [ -f "#{dir}/started" ]; then exit 0; fi
          touch "#{dir}/started"
          echo "startup failed" >&2
          exit 3
        fi
        echo "'claim0' does not depend on any axioms"
      SH
      runner = described_class.new(lean:)
      result = runner.run(theorem)
      expect(result.outcome).to eq(:crashed)
      expect(result.status.exitstatus).to eq(3)
      expect(result.stderr).to include("startup failed")
      expect(runner.run(theorem)).to be_proved
    end
  end
end

RSpec.describe RSpecLean::Prover::Runner, "shared startup" do
  include_context "distance"
  include FakeProcesses

  it "shares a successful startup across concurrent runners using the same binary" do
    Dir.mktmpdir do |dir|
      lean = fake_lean(dir, <<~SH)
        if [ "$2" = "Warmup.lean" ]; then
          echo started >> "#{dir}/starts"
          sleep 0.2
          exit 0
        fi
        echo "'claim0' does not depend on any axioms"
      SH
      proof = theorem
      threads = Array.new(2) { Thread.new { described_class.new(lean:).run(proof) } }
      expect(threads.map(&:value)).to all(be_proved)
      expect(File.readlines("#{dir}/starts").size).to eq(1)
    end
  end
end

RSpec.describe RSpecLean::Prover::Runner, "Windows line endings" do
  include_context "distance"
  include FakeProcesses

  it "accepts audited counterexamples with CRLF line endings" do
    guarded = item.with(guard: binary(:>, a, b), claim: binary(:<, a, b))
    Dir.mktmpdir do |dir|
      lean = fake_lean(dir, <<~SH)
        if [ "$2" = "Warmup.lean" ]; then exit 0; fi
        printf "'counterexample_guard' does not depend on any axioms\\r\\n"
        printf "'counterexample_claim' does not depend on any axioms\\r\\n"
      SH
      result = described_class.new(lean:).run(theorem.with(obligations: [guarded]))
      expect(result.outcome).to eq(:counterexample)
      expect(RSpecLean::Verifier.interpret(result, nil)).to be_counterexample
    end
  end
end

RSpec.describe RSpecLean::Prover::Strategy, "counterexample evidence" do
  include LeanToolchain::Helpers

  include_context "distance"

  it "requires Lean to check both displayed values even if the comparison is false either way" do
    bad = theorem.with(obligations: [item.with(claim: binary(:>, a, b))])
    candidate = RSpecLean::Counterexample::Search.new.call(bad).candidate
    source = described_class.new(bad).counterexample_source(candidate.with(left: -7, right: 8))
    expect(source).to include("= false) ∧", "= (-7 : Int)) ∧", "= (8 : Int))")
  end

  it "does not take the refutation of a guard as confirmation of a candidate" do
    bad = theorem.with(obligations: [item.with(guard: binary(:<, a, b), claim: binary(:>, a, b))])
    detail = RSpecLean::Counterexample::Search.new.call(bad).candidate
    output = "Tactic `decide` proved that the proposition false = true is false"
    result = RSpecLean::Prover::Result.new(:counterexample, nil, output, "", detail.inputs, detail)
    expect(RSpecLean::Verifier.interpret(result, nil)).not_to be_counterexample
  end

  it "rejects mismatched operand values in a real confirmation proof", :lean do
    require_lean!
    bad = theorem.with(obligations: [item.with(claim: binary(:>, a, b))])
    outcome = RSpecLean::Counterexample::Search.new.call(bad)
    search = ->(_) { outcome.with(candidate: outcome.candidate.with(left: -7)) }
    expect(RSpecLean::Prover::Runner.new(search:).run(bad).outcome).to eq(:disagreement)
  end
end

RSpec.describe RSpecLean::Prover::Warmup, "concurrent deadlines" do
  it "lets a waiter time out without cancelling a longer startup" do
    Dir.mktmpdir do |dir|
      lean = File.join(dir, "lean")
      File.write(lean, "")
      entered = Queue.new
      release = Queue.new
      starter = Thread.new do
        described_class.ensure(dir, lean, 5) do
          entered << true
          release.pop
          Process.spawn("true")
        end
      end
      entered.pop
      result = described_class.ensure(dir, lean, 0.01) { raise "duplicate startup" }
      expect(result.outcome).to eq(:timeout)
      release << true
      expect(starter.value).to be_nil
      expect(described_class.ensure(dir, lean, 1) { raise "startup lost" }).to be_nil
    ensure
      release << true
      starter.join
    end
  end

  it "starts Lean again for a waiter when the shared startup is interrupted" do
    Dir.mktmpdir do |dir|
      lean = File.join(dir, "lean")
      File.write(lean, "")
      entered = Queue.new
      starter = Thread.new do
        described_class.ensure(dir, lean, 5) do
          entered << true
          sleep
        end
      end
      entered.pop
      restarted = false
      waiter = Thread.new do
        described_class.ensure(dir, lean, 5) do
          restarted = true
          Process.spawn("true")
        end
      end
      Thread.pass until waiter.stop?
      starter.kill.join
      expect(waiter.value).to be_nil
      expect(restarted).to be(true)
    end
  end
end
