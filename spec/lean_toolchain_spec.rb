# frozen_string_literal: true

require "rbconfig"
require "tmpdir"
require_relative "support/lean_toolchain"

# Creates an empty executable file for PATH lookups.
module FakeExecutable
  def executable(dir, name)
    path = File.join(dir, name)
    File.write(path, "#!/bin/sh\n")
    File.chmod(0o755, path)
    path
  end
end

RSpec.describe LeanToolchain, ".find", :lean do
  include FakeExecutable

  it "finds lean and lake on PATH" do
    Dir.mktmpdir do |dir|
      lake = executable(dir, "lake")
      executable(dir, "lean")
      expect(described_class.find("lake", path: dir, windows: false)).to eq(lake)
      expect(described_class.missing(path: dir, windows: false)).to be_empty
    end
  end

  it "reports lake as missing when only lean is on PATH" do
    Dir.mktmpdir do |dir|
      executable(dir, "lean")
      expect(described_class.missing(path: dir, windows: false)).to eq(["lake"])
    end
  end

  it "honours PATHEXT on Windows" do
    Dir.mktmpdir do |dir|
      lake = executable(dir, "lake.exe")
      executable(dir, "lean.exe")
      expect(described_class.find("lake", path: "C:\\nowhere;#{dir}", pathext: ".COM;.EXE", windows: true)).to eq(lake)
      expect(described_class.missing(path: dir, pathext: ".EXE", windows: true)).to be_empty
      expect(described_class.find("lake", path: dir, pathext: ".BAT", windows: true)).to be_nil
    end
  end
end

RSpec.describe LeanToolchain, ".run", :lean do
  it "terminates descendants on Windows" do
    allow(Gem).to receive(:win_platform?).and_return(true)
    expect(described_class).to receive(:system)
      .with("taskkill", "/T", "/F", "/PID", "42", out: File::NULL, err: File::NULL).and_return(true)
    described_class.kill(42)
  end

  it "kills the child before propagating an interrupt" do
    allow(described_class).to receive(:stop).and_raise(Interrupt)
    expect(described_class).to receive(:kill).and_call_original
    expect { described_class.run(RbConfig.ruby, "-e", "sleep 30", chdir: Dir.pwd) }.to raise_error(Interrupt)
  end

  it "kills a command that runs past its timeout and reports its stderr" do
    script = "$stderr.puts 'waiting for lake.lock'; $stderr.flush; spawn(RbConfig.ruby, '-e', 'sleep 60'); sleep 60"
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    expect { described_class.run(RbConfig.ruby, "-e", script, chdir: Dir.pwd, timeout: 5.0) }
      .to raise_error(LeanToolchain::TimeoutError, /timed out after 5s\nwaiting for lake\.lock/)
    expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 30
  end

  it "returns output and status of a command that finishes" do
    output, errors, status = described_class.run(RbConfig.ruby, "-e", "print $stdin.read.upcase; warn 'w'",
                                                 chdir: Dir.pwd, input: "ok")
    expect([output, errors.strip, status.success?]).to eq(["OK", "w", true])
  end
end

RSpec.describe LeanToolchain, "timeout diagnostics" do
  it "supports a message-only raise" do
    expect { raise LeanToolchain::TimeoutError, "timed out" }
      .to raise_error(LeanToolchain::TimeoutError, "timed out")
  end

  it "omits the setting when a command timeout was not supplied by the runner" do
    error = LeanToolchain::TimeoutError.new(["lean"])
    expect(error.message).to start_with("lean timed out")
    expect(error.message).not_to include("RSPEC_LEAN_TIMEOUT")
  end

  it "names the default timeout setting without exposing the child environment" do
    stub_const("LeanToolchain::TIMEOUT", 0.01)
    env = { "UNRELATED_VARIABLE" => "unrelated-value", "UNSET_VARIABLE" => nil }

    expect { described_class.run(env, RbConfig.ruby, "-e", "sleep 30", chdir: Dir.pwd) }
      .to raise_error(LeanToolchain::TimeoutError) do |error|
        expect(error.message).to include("timed out after 0.01s (RSPEC_LEAN_TIMEOUT)")
        expect(error.message).not_to match(/UNRELATED_VARIABLE|unrelated-value|UNSET_VARIABLE/)
      end
  end
end
