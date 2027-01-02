# frozen_string_literal: true

require "rspec/core/sandbox"
require_relative "../support/calculator"

# Runs an isolated RSpec example group using `prove` inside RSpec::Core::Sandbox.
module RSpecProofRunner
  module_function

  def run(target, method_name, **types, &block)
    RSpec::Core::Sandbox.sandboxed do
      group = RSpec.describe(target) { prove(method_name, **types, &block) }
      group.run(RSpec::Core::NullReporter)
      group
    end
  end

  def execute(target, method_name, **types, &)
    run(target, method_name, **types, &).examples.first.execution_result
  end
end

RSpec.shared_context "with isolated verifier" do
  around do |example|
    previous = RSpecLean.configuration.verifier
    example.run
  ensure
    RSpecLean.configuration.verifier = previous
  end
end

RSpec.describe RSpec::Lean do
  it "has a version number and Error subclassing StandardError" do
    expect(RSpec::Lean::VERSION).not_to be_nil
    expect(RSpec::Lean::Error).to be < StandardError
  end
end

RSpec.describe RSpec::Lean, "prove adapter" do
  include_context "with isolated verifier"

  it "registers one example with described_class as target and passes when proved" do
    captured = nil
    RSpecLean.configuration.verifier = lambda do |spec|
      captured = spec
      RSpecLean::Result.proved
    end
    group = RSpecProofRunner.run(Calculator, :add, a: Integer, b: Integer) do |a, b|
      expect(subject.add(a, b)).to eq(a + b)
    end

    expect(captured.location).to eq([__FILE__, group.examples.first.metadata[:line_number]])
    expect(group.examples.first.description).to eq("proves #add")
    expect(group.examples.size).to eq(1)
    expect([captured.target, captured.method_name]).to eq([Calculator, :add])
    expect(group.examples.first.execution_result.status).to eq(:passed)
  end
end

RSpec.describe RSpec::Lean, "singleton prove adapter" do
  include_context "with isolated verifier"

  it "registers singleton class and module proofs with .method descriptions" do
    captured = nil
    RSpecLean.configuration.verifier = lambda do |spec|
      captured = spec
      RSpecLean::Result.proved
    end
    mod = Module.new do
      module_function

      def double(value:) = value * 2
    end
    group = RSpecProofRunner.run(mod, ".double", value: Integer) do |value|
      expect(described_class.double(value:)).to eq(value * 2)
    end

    expect(group.examples.first.description).to eq("proves .double")
    expect([captured.target, captured.method_name, captured.kind]).to eq([mod, :double, :singleton])
    expect(group.examples.first.execution_result.status).to eq(:passed)
  end
end

RSpec.describe RSpec::Lean, "declaration and defaults" do
  it "rejects non-symbol metadata" do
    expect do
      RSpec::Core::Sandbox.sandboxed do
        RSpec.describe(Calculator) { prove(:increment, "tag", a: Integer) { |a| a } }
      end
    end.to raise_error(RSpecLean::SpecificationError, /metadata/)
  end

  it "fails a block without an expectation as unsupported before Lean runs" do
    execution = RSpecProofRunner.execute(Calculator, :increment, a: Integer) { |a| a }
    expect(execution.status).to eq(:failed)
    expect(execution.exception).to be_a(RSpec::Expectations::ExpectationNotMetError)
    expect(execution.exception.message).to include("Verification unsupported for Calculator#increment")
  end

  it "raises SpecificationError at definition time for invalid specifications" do
    expect { RSpecProofRunner.run(Calculator, :add) { raise "unexpected execution" } }
      .to raise_error(RSpecLean::SpecificationError)
  end
end

RSpec.describe RSpec::Lean, "example metadata location" do
  it "records the calling spec file and line in example metadata" do
    expected_line = __LINE__ + 3
    group = RSpec::Core::Sandbox.sandboxed do
      RSpec.describe(Calculator) do
        prove(:add, :proof, a: Integer, b: Integer) do |a, b|
          expect(subject.add(a, b)).to eq(a + b)
        end
      end
    end
    metadata = group.examples.first.metadata

    expect(metadata).to include(proof: true)
    expect(metadata[:file_path]).to end_with("spec/rspec/lean_spec.rb")
    expect(metadata[:line_number]).to eq(expected_line)
    expect(metadata[:location]).to end_with("spec/rspec/lean_spec.rb:#{expected_line}")
  end
end

RSpec.describe RSpec::Lean, "non-proved failure statuses" do
  include_context "with isolated verifier"

  it "fails with status name, counterexample inputs, unsupported reason, and verifier message" do
    [
      [RSpecLean::Result.unproved, ["unproved"]],
      [RSpecLean::Result.counterexample({ a: -1, b: 2 }, message: "sum negative"),
       ["counterexample", "a=-1", "b=2", "sum negative"]],
      [RSpecLean::Result.unsupported("Float is not supported", message: "use Integer"),
       ["unsupported", "Float is not supported", "use Integer"]]
    ].each do |result, expected_fragments|
      RSpecLean.configuration.verifier = ->(_spec) { result }
      execution = RSpecProofRunner.execute(Calculator, :add, a: Integer, b: Integer) do |a, b|
        expect(subject.add(a, b)).to eq(a + b)
      end

      expect(execution.status).to eq(:failed)
      expected_fragments.each { |fragment| expect(execution.exception.message).to include(fragment) }
    end
  end
end

RSpec.describe RSpec::Lean, "error status" do
  include_context "with isolated verifier"

  it "raises RSpecLean::VerificationError when verifier returns error" do
    RSpecLean.configuration.verifier = ->(_spec) { RSpecLean::Result.error("Lean failed") }
    execution = RSpecProofRunner.execute(Calculator, :add, a: Integer, b: Integer) do |a, b|
      expect(subject.add(a, b)).to eq(a + b)
    end

    expect(execution.status).to eq(:failed)
    expect(execution.exception).to be_a(RSpecLean::VerificationError)
    expect(execution.exception.message).to include("Lean failed")
  end

  it "rejects missing and non-callable verifiers" do
    [nil, Object.new].each do |verifier|
      RSpecLean.configuration.verifier = verifier
      result = RSpecProofRunner.execute(Calculator, :increment, a: Integer) { |a| a }
      expect(result.exception).to be_a(RSpecLean::VerificationError)
      expect(result.exception.message).to include("respond to call")
    end
  end

  it "preserves the verifier exception" do
    original = ArgumentError.new("bad input")
    RSpecLean.configuration.verifier = ->(_) { raise original }
    result = RSpecProofRunner.execute(Calculator, :increment, a: Integer) { |a| a }
    expect(result.exception).to be_a(RSpecLean::VerificationError)
    expect(result.exception.cause).to equal(original)
  end
end

require "tempfile"
require_relative "../fixtures/integration/calculators"

RSpec.describe RSpec::Lean, "counterexample reporting through prove" do
  def run_prove_source(source, lean_script)
    previous = RSpecLean.configuration.lean
    Dir.mktmpdir do |dir|
      lean_path = File.join(dir, "lean")
      File.write(lean_path, "#!/bin/sh\n#{lean_script}\n", perm: 0o700)
      spec_path = File.join(dir, "proof_spec.rb")
      File.write(spec_path, source)
      RSpecLean.configuration.lean = lean_path
      result = nil
      RSpec::Core::Sandbox.sandboxed do
        load(spec_path)
        group = RSpec.world.example_groups.first
        group.run(RSpec::Core::NullReporter)
        result = group.examples.first.execution_result
      end
      [result, spec_path]
    end
  ensure
    RSpecLean.configuration.lean = previous
  end

  it "reports inputs, failed condition line, and left/right values without calling the target method" do
    source = <<~RUBY
      # frozen_string_literal: true

      RSpec.describe OffByOneCalculator do
        prove :increment, a: Integer do |a|
          expect(subject.increment(a)).to eq(a + 1)
        end
      end
    RUBY
    called = false
    trace = TracePoint.new(:call) do |tp|
      called = true if tp.defined_class == OffByOneCalculator && tp.method_id == :increment
    end

    execution = nil
    spec_path = nil
    trace.enable do
      execution, spec_path = run_prove_source(source, <<~SH)
        if [ "$2" = "Warmup.lean" ]; then exit 0; fi
        echo "'counterexample_claim' does not depend on any axioms"
        exit 0
      SH
    end

    expect(called).to be(false)
    expect(execution.status).to eq(:failed)
    expect(execution.exception).to be_a(RSpec::Expectations::ExpectationNotMetError)
    expect(execution.exception.message).to include(
      "Verification failed with counterexample for OffByOneCalculator#increment",
      "a=0",
      "left=2, right=1 (==)",
      "at #{spec_path}:5"
    )
  end

  it "raises VerificationError when IR evaluation and Lean disagree on a counterexample" do
    source = <<~RUBY
      # frozen_string_literal: true

      RSpec.describe OffByOneCalculator do
        prove :increment, a: Integer do |a|
          expect(subject.increment(a)).to eq(a + 1)
        end
      end
    RUBY
    execution, = run_prove_source(source, <<~SH)
      if [ "$2" = "Warmup.lean" ]; then exit 0; fi
      line=$(grep -n ':= by' Proof.lean | head -n 1 | cut -d: -f1)
      echo "Proof.lean:$((line + 1)):2: error: tactic 'decide' failed" >&2
      exit 1
    SH

    expect(execution.status).to eq(:failed)
    expect(execution.exception).to be_a(RSpecLean::VerificationError)
    expect(execution.exception.message).to include("disagreed", "a=0")
  end

  it "reports checked combinations clearly as unproved when no counterexample is found" do
    source = <<~RUBY
      # frozen_string_literal: true

      RSpec.describe IntegrationCalculator do
        prove :distance, a: Integer, b: Integer do |a, b|
          expect(subject.distance(a, b)).to eq((a - b).abs)
        end
      end
    RUBY
    execution, = run_prove_source(source, <<~SH)
      if [ "$2" = "Warmup.lean" ]; then exit 0; fi
      line=$(grep -n ':= by' Proof.lean | head -n 1 | cut -d: -f1)
      echo "Proof.lean:$((line + 1)):2: error: unsolved goals" >&2
      exit 1
    SH

    expect(execution.status).to eq(:failed)
    expect(execution.exception).to be_a(RSpec::Expectations::ExpectationNotMetError)
    expect(execution.exception.message).to include(
      "Verification unproved for IntegrationCalculator#distance",
      "checked combinations (not proved)"
    )
    expect(execution.exception.message).to match(/no counterexample found in \d+ checked combinations \(not proved\)/)
  end
end
