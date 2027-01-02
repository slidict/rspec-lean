# frozen_string_literal: true

require "spec_helper"
require "minitest"
require_relative "../support/calculator"

# The pipeline with fake stages: no source files, no Lean.
module VerifierDoubles
  Stage = Struct.new(:calls, :value, :error) do
    def call_stage(name, input)
      calls << [name, input]
      raise error if error

      value
    end
  end

  def spec
    @spec ||= RSpecLean::Specification.new(Calculator, :distance, { a: Integer, b: Integer }, proc {
      raise "ran"
    }, :rspec,
                                           ["proofs.rb", 4])
  end

  def outcome(name, stdout: "", stderr: "", counterexample: nil)
    RSpecLean::Prover::Result.new(name, nil, stdout, stderr, counterexample)
  end

  def verifier(calls, outcome: nil, validation_error: nil)
    validator = Stage.new(calls, :theorem, validation_error)
    generator = Stage.new(calls, "def specification : Prop := True")
    prover = Stage.new(calls, outcome)
    validator.define_singleton_method(:validate) { |input| call_stage(:validate, input) }
    generator.define_singleton_method(:generate) { |input| call_stage(:generate, input) }
    prover.define_singleton_method(:run) { |input| call_stage(:prove, input) }
    RSpecLean::Verifier.new(prover:, validator:, generator:)
  end
end

RSpec.describe RSpecLean::Verifier do
  include VerifierDoubles

  it "validates, generates and proves in order, passing the IR theorem along" do
    calls = []
    result = verifier(calls, outcome: outcome(:proved)).call(spec)

    expect(result).to be_proved
    expect(calls).to eq([[:validate, spec], %i[generate theorem], %i[prove theorem]])
  end

  it "reports unsupported source with its reason and location, without generating or proving" do
    calls = []
    error = RSpecLean::SpecificationError.new("calc.rb:15:5: unsupported if_node return 0 if a == 1")
    result = verifier(calls, validation_error: error).call(spec)

    expect(result).to be_unsupported
    expect(result.reason).to eq("unsupported if_node return 0 if a == 1")
    expect(result.location).to eq(["calc.rb", 15, 5])
    expect(calls.map(&:first)).to eq([:validate])
  end

  it "falls back to the declaration location for an unlocated reason" do
    result = verifier([], validation_error: RSpecLean::SpecificationError.new("unsupported initialization")).call(spec)
    expect([result.reason, result.location]).to eq(["unsupported initialization", ["proofs.rb", 4]])
  end
end

RSpec.describe RSpecLean::Verifier, ".unsupported locations" do
  include VerifierDoubles

  {
    "lib/a.rb:12: reason" => ["reason", ["lib/a.rb", 12]],
    "lib/a.rb:12:3: reason" => ["reason", ["lib/a.rb", 12, 3]],
    "C:/x/a.rb:12:3: reason" => ["reason", ["C:/x/a.rb", 12, 3]],
    "no location here" => ["no location here", ["proofs.rb", 4]]
  }.each do |message, expected|
    it "reads the location of #{message.inspect}" do
      result = described_class.unsupported(message, spec)
      expect([result.reason, result.location]).to eq(expected)
    end
  end

  it "parses an adversarial message in linear time" do
    message = "a:9: #{'a:9: a' * 50_000}"
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result = described_class.unsupported(message, spec)
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    expect(result.location).to eq(["a", 9])
    expect(elapsed).to be < 1
  end
end

RSpec.describe RSpecLean::Verifier, ".interpret for proof outcomes" do
  include VerifierDoubles

  it "passes only a proved outcome" do
    statuses = %i[proved not_proved counterexample unsupported].map do |name|
      described_class.interpret(outcome(name, stderr: "Proof.lean:3:4: error: failed"), spec).status
    end
    expect(statuses).to eq(%i[proved unproved unproved unsupported])
  end

  it "keeps the Lean error as the unproved message" do
    result = described_class.interpret(outcome(:not_proved, stdout: "info\nProof.lean:5:49: error: unsolved goals\n x"),
                                       spec)
    expect(result.message).to eq("Proof.lean:5:49: error: unsolved goals\n x")
  end

  it "reports a counterexample only when Lean refuted the proposition" do
    refuted = "Proof.lean:2:19: error: Tactic `decide` proved that the proposition\n  1 = 2\nis false"
    result = described_class.interpret(outcome(:counterexample, stdout: refuted, counterexample: {}), spec)
    expect(result).to be_counterexample
    expect(result.counterexample).to eq({})

    silent = described_class.interpret(outcome(:counterexample, counterexample: {}), spec)
    expect(silent).to be_unproved
  end
end

RSpec.describe RSpecLean::Verifier, ".interpret for environment failures" do
  include VerifierDoubles

  it "turns a missing Lean, a timeout and a crash into errors with their reason" do
    results = %i[lean_unavailable timeout crashed].map do |name|
      described_class.interpret(outcome(name, stderr: "No such file or directory - lean"), spec)
    end
    expect(results).to all(be_error)
    expect(results.map(&:reason)).to eq(%i[lean_unavailable timeout crashed])
    expect(results.first.message).to eq(
      "Lean is not available while verifying Calculator#distance: No such file or directory - lean"
    )
  end

  it "turns a failed proof audit into an error, never a pass" do
    result = described_class.interpret(outcome(:forbidden), spec)
    expect([result.status, result.reason]).to eq(%i[error forbidden])
  end

  it "rejects an unknown prover outcome" do
    expect { described_class.interpret(outcome(:maybe), spec) }.to raise_error(ArgumentError, /maybe/)
  end
end

RSpec.describe RSpecLean::Configuration do
  it "defaults to the Lean pipeline with the lean executable and a 10 second limit" do
    config = described_class.new
    expect([config.lean, config.timeout, config.download_timeout]).to eq(["lean", 10, nil])
    expect(config.verifier).to respond_to(:call)
  end

  it "gives startup at least the configured timeout unless startup_timeout is set" do
    config = described_class.new
    expect(config.startup_timeout).to eq(60)
    config.timeout = 180
    expect(config.startup_timeout).to eq(180)
    config.startup_timeout = 30
    expect(config.startup_timeout).to eq(30)
    config.reset!
    expect(config.startup_timeout).to eq(60)
  end

  it "passes download_timeout to the runner separately from timeout" do
    config = described_class.new
    config.lean = "/nonexistent/lean"
    config.download_timeout = 120
    allow(RSpecLean::Prover::Runner).to receive(:new).and_call_original
    config.verifier.call(RSpecLean::Dsl::Specification.build(
                           target: Calculator, method_name: :increment, parameters: { a: Integer },
                           body: ->(a) { a + 1 }, syntax: :rspec, location: [__FILE__, __LINE__]
                         ))
    expect(RSpecLean::Prover::Runner).to have_received(:new).with(hash_including(timeout: 10, download_timeout: 120))
  end

  it "rejects a download_timeout that is not a positive number" do
    expect { RSpecLean::Prover::Runner.new(download_timeout: 0) }.to raise_error(ArgumentError, /download_timeout/)
  end

  it "builds the runner from the current settings for each verification" do
    # The validator resolves the fixture's test class only once it is loaded.
    stub_const("CalculatorProofTest", Class.new(Minitest::Test))
    config = described_class.new
    config.lean = "/nonexistent/lean"
    spec = RSpecLean::Dsl::Specification.build(
      target: Calculator, method_name: :increment, parameters: { a: Integer },
      body: ->(a) { a + 1 }, syntax: :minitest, location: [File.expand_path("../fixtures/minitest_proofs.rb", __dir__),
                                                           14]
    )
    result = config.verifier.call(spec)
    expect([result.status, result.reason]).to eq(%i[error lean_unavailable])
  end
end
