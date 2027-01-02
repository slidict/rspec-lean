# frozen_string_literal: true

require "fileutils"

# Stand-ins for Lean and elan, and checks on the processes they leave behind.
module FakeProcesses
  def fake_lean(dir, script)
    path = "#{dir}/lean"
    File.write(path, "#!/bin/sh\n#{script}\n", perm: 0o700)
    path
  end

  # An elan home: bin/elan with bin/lean linked to it, as elan installs them.
  def elan_home(dir, installed: true)
    FileUtils.mkdir_p("#{dir}/bin")
    File.write("#{dir}/bin/elan", "#!/bin/sh\necho proxy-ran\nexit 1\n", perm: 0o700)
    File.link("#{dir}/bin/elan", "#{dir}/bin/lean")
    return unless installed

    toolchain = "#{dir}/toolchains/#{RSpecLean::Prover::Toolchain.directory}/bin"
    FileUtils.mkdir_p(toolchain)
    File.write("#{toolchain}/lean", <<~SH, perm: 0o700)
      #!/bin/sh
      echo "toolchain-ran ELAN_TOOLCHAIN=$ELAN_TOOLCHAIN pinned=$(cat lean-toolchain)"
      exit 0
    SH
  end

  # Gone, or a zombie waiting for a reaper that is not this process.
  def gone?(pid)
    20.times do
      Process.kill(0, pid)
      return true if zombie?(pid)

      sleep 0.1
    end
    Process.kill(0, pid)
    zombie?(pid)
  rescue Errno::ESRCH
    true
  end

  def zombie?(pid)
    File.read("/proc/#{pid}/stat")[/.*\) (\w)/, 1] == "Z"
  rescue Errno::ENOENT
    Process.kill(0, pid)
    false
  end

  # Makes removing any workspace but dir fail; the paths go to leaked.
  def fail_cleanup(dir, leaked)
    allow(FileUtils).to receive(:remove_entry).and_call_original
    allow(FileUtils).to receive(:remove_entry).with(satisfy { |path| path != dir }) do |path|
      leaked << path
      raise Errno::EACCES, path
    end
  end

  # Records the pid of every spawned process.
  def record_spawns(pids)
    allow(Process).to receive(:spawn).and_wrap_original do |original, *args, **opts|
      original.call(*args, **opts).tap { |pid| pids << pid }
    end
  end

  # Raises Interrupt in the wait loop once the fake Lean has started its own child.
  def interrupt_when_started(marker)
    allow(RSpecLean::Prover::Child).to receive(:new).and_wrap_original do |original, *args|
      original.call(*args).tap do |child|
        allow(child).to receive(:sleep) do
          sleep 0.05 until File.size?(marker)
          raise Interrupt
        end
      end
    end
  end

  def without_fsize_limit(runner)
    allow(runner).to receive(:options).and_wrap_original do |original, *args|
      original.call(*args).except(:rlimit_fsize)
    end
  end
end
