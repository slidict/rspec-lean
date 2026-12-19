# frozen_string_literal: true

require "rspec_lean/prover/runner"
require_relative "../support/distance"
require_relative "../support/fake_processes"

RSpec.describe RSpecLean::Prover::Toolchain do
  include FakeProcesses

  let(:name) { File.read(File.expand_path("../../lean-toolchain", __dir__)).strip }

  it "pins the toolchain the gem ships" do
    expect(described_class::NAME).to eq(name)
    expect(described_class.directory).to eq(name.gsub("/", "--").gsub(":", "---"))
  end

  it "finds the proxy on PATH and resolves it to the pinned toolchain" do
    Dir.mktmpdir do |dir|
      elan_home(dir)
      original = ENV.fetch("PATH")
      ENV["PATH"] = "#{dir}/bin"
      expect(described_class.resolve("lean")).to eq([:run, "#{dir}/toolchains/#{described_class.directory}/bin/lean"])
    ensure
      ENV["PATH"] = original
    end
  end

  it "runs a binary that is not an elan proxy as given" do
    Dir.mktmpdir do |dir|
      fake_lean(dir, "exit 0")
      File.write("#{dir}/elan", "#!/bin/sh\nexit 0\n", perm: 0o700)
      expect(described_class.resolve("#{dir}/lean")).to eq([:run, "#{dir}/lean"])
    end
  end
end

RSpec.describe RSpecLean::Prover::Runner, "toolchain" do
  include_context "distance"
  include FakeProcesses

  let(:name) { RSpecLean::Prover::Toolchain::NAME }

  it "runs the pinned toolchain's binary with the toolchain set, never the elan proxy" do
    Dir.mktmpdir do |dir|
      elan_home(dir)
      result = described_class.new(lean: "#{dir}/bin/lean").run(theorem)
      expect(result.stdout).to include("toolchain-ran", "ELAN_TOOLCHAIN=#{name}", "pinned=#{name}")
      expect(result.stdout).not_to include("proxy-ran")
    end
  end

  it "reports a missing toolchain as unavailable without starting elan" do
    Dir.mktmpdir do |dir|
      elan_home(dir, installed: false)
      expect(Process).not_to receive(:spawn)
      result = described_class.new(lean: "#{dir}/bin/lean").run(theorem)
      expect(result.outcome).to eq(:lean_unavailable)
      expect(result.stderr).to include("#{name} is not installed")
    end
  end
end

RSpec.describe RSpecLean::Prover::Runner, "output limits" do
  include_context "distance"
  include FakeProcesses

  let(:limit) { described_class::OUTPUT_LIMIT }
  let(:flood) { "head -c #{limit * 2} /dev/zero | tr '\\0' x" }

  def run_fake(script, without_fsize: false)
    Dir.mktmpdir do |dir|
      runner = described_class.new(lean: fake_lean(dir, script))
      without_fsize_limit(runner) if without_fsize
      runner.run(theorem)
    end
  end

  it "reports output beyond the limit as a crash and keeps only the limit" do
    [false, true].each do |without_fsize|
      result = run_fake("#{flood}; echo 'Proof.lean:5:2: error: failed'; exit 1", without_fsize:)
      expect(result.outcome).to eq(:crashed)
      expect(result.stdout.bytesize).to be <= limit
      expect(result.stderr).to include("Lean output exceeded #{limit} bytes")
    end
  end

  it "keeps a successful proof whose output was cut" do
    result = run_fake("echo \"'claim0' does not depend on any axioms\"; #{flood}", without_fsize: true)
    expect(result.outcome).to eq(:proved)
  end
end
