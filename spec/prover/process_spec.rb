# frozen_string_literal: true

require "rspec_lean/prover/runner"
require_relative "../support/distance"
require_relative "../support/fake_processes"

RSpec.shared_context "with a child past its deadline" do
  let(:pid) { 123 }
  let(:child) { RSpecLean::Prover::Child.new(pid, 0.001) }
  let(:exited) { instance_double(Process::Status, signaled?: false, success?: true) }

  before { allow(Process).to receive(:wait2).with(pid, Process::WNOHANG).and_return(nil) }
end

RSpec.describe RSpecLean::Prover::Child, "on Windows" do
  include_context "with a child past its deadline"

  before { stub_const("File::ALT_SEPARATOR", "\\") }

  it "kills the whole tree with taskkill" do
    expect(Process).to receive(:spawn)
      .with("taskkill", "/T", "/F", "/PID", "123", out: File::NULL, err: File::NULL).and_return(9)
    expect(Process).to receive(:wait2).with(9).and_return([9, exited])
    expect(Process).not_to receive(:kill)
    expect(Process).to receive(:wait2).with(pid).and_return([pid, :killed])
    expect(child.wait).to eq([:killed, true])
  end

  it "falls back to killing the child when taskkill fails" do
    allow(Process).to receive(:spawn).and_raise(Errno::ENOENT)
    expect(Process).to receive(:kill).with("KILL", pid)
    allow(Process).to receive(:wait2).with(pid).and_return([pid, :killed])
    expect(child.wait).to eq([:killed, true])
  end
end

RSpec.describe RSpecLean::Prover::Child, "at the deadline" do
  include_context "with a child past its deadline"

  it "keeps the real status of a child that exited during the final check" do
    allow(child).to receive(:poll).and_return(nil)
    allow(Process).to receive(:wait2).with(pid, Process::WNOHANG).and_return([pid, exited])
    expect(Process).not_to receive(:kill)
    expect(child.wait).to eq([exited, false])
  end

  it "keeps the real status when the child is gone before the kill" do
    expect(Process).to receive(:kill).with("KILL", -pid).and_raise(Errno::ESRCH)
    allow(Process).to receive(:wait2).with(pid).and_return([pid, exited])
    expect(child.wait).to eq([exited, false])
  end

  it "keeps the result of a real child that finished just before the kill" do
    real = Process.spawn("sh", "-c", "exit 0", pgroup: true)
    sleep 0.3 # Let it exit; unreaped, it stays a zombie in its group.
    allow(Process).to receive(:wait2).and_call_original
    allow(Process).to receive(:wait2).with(real, Process::WNOHANG).and_return(nil)
    status, expired = described_class.new(real, 0.001).wait
    expect([status.exitstatus, expired]).to eq([0, false])
  end
end

RSpec.describe RSpecLean::Prover::Runner, "interrupted runs" do
  include_context "distance"
  include FakeProcesses

  it "kills and reaps the process group, keeping the exception over a failed cleanup" do
    Dir.mktmpdir do |dir|
      lean = fake_lean(dir, "sleep 30 & echo $! > #{dir}/grandchild; wait")
      record_spawns(spawned = [])
      interrupt_when_started("#{dir}/grandchild")
      fail_cleanup(dir, leaked = [])

      expect do
        described_class.new(lean:).run(theorem)
      end.to raise_error(Interrupt).and output(/could not remove/).to_stderr
      expect([gone?(spawned.first), gone?(Integer(File.read("#{dir}/grandchild")))]).to eq([true, true])
    ensure
      FileUtils.rm_rf(leaked)
    end
  end
end

RSpec.describe RSpecLean::Prover::Runner, "cleanup failures" do
  include_context "distance"
  include FakeProcesses

  it "returns timeout even when the temporary directory cannot be removed" do
    Dir.mktmpdir do |dir|
      lean = fake_lean(dir, "exec sleep 30")
      fail_cleanup(dir, leaked = [])
      result = nil
      expect { result = described_class.new(lean:, timeout: 0.2).run(theorem) }.to output(/could not remove/).to_stderr
      expect(result.outcome).to eq(:timeout)
    ensure
      FileUtils.rm_rf(leaked)
    end
  end
end

RSpec.describe FakeProcesses, "#gone?" do
  include FakeProcesses

  it "returns true when /proc stat disappears right after the liveness check" do
    first = true
    allow(Process).to receive(:kill).with(0, 123) do
      raise Errno::ESRCH unless first

      first = false
    end
    allow(File).to receive(:read).with("/proc/123/stat").and_raise(Errno::ENOENT)
    expect(gone?(123)).to be(true)
  end

  it "keeps polling when /proc stat is missing for a live process" do
    allow(Process).to receive(:kill).with(0, 123).and_return(1)
    allow(File).to receive(:read).with("/proc/123/stat").and_raise(Errno::ENOENT)
    allow(self).to receive(:sleep)
    expect(gone?(123)).to be(false)
  end

  it "returns true when /proc stat reports a zombie" do
    allow(Process).to receive(:kill).with(0, 123).and_return(1)
    allow(File).to receive(:read).with("/proc/123/stat").and_return("123 (sleep) Z 1 123")
    expect(gone?(123)).to be(true)
  end
end
