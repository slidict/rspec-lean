# frozen_string_literal: true

require "open3"

# Finds and runs the Lean toolchain for the specs that need it.
#
# Specs that need Lean skip when `lean` or `lake` is not on PATH, unless
# RSPEC_LEAN_REQUIRE_LEAN=1 is set (CI sets it in the Lean job), in which
# case they fail.
module LeanToolchain
  REQUIRE_VARIABLE = "RSPEC_LEAN_REQUIRE_LEAN"
  COMMANDS = %w[lean lake].freeze
  # Seconds a single `lake` call may take. A stale lock file makes `lake build`
  # wait silently, so every call has a limit.
  TIMEOUT = Integer(ENV.fetch("RSPEC_LEAN_TIMEOUT", "600"))
  WINDOWS_EXTENSIONS = %w[.COM .EXE .BAT .CMD].freeze

  # Raised when a command runs past its timeout. The message carries its stderr.
  class TimeoutError < StandardError; end

  module_function

  def required?
    ENV[REQUIRE_VARIABLE] == "1"
  end

  # The full path of an executable on PATH, or nil. On Windows the name is
  # tried with each PATHEXT extension, as the shell does.
  def find(command, path: ENV.fetch("PATH", ""), pathext: ENV.fetch("PATHEXT", ""), windows: Gem.win_platform?)
    separator = windows ? ";" : File::PATH_SEPARATOR
    names = windows ? extensions(pathext).flat_map { |ext| [command + ext, command + ext.downcase] }.uniq : [command]
    path.split(separator).reject(&:empty?).each do |dir|
      names.each do |name|
        candidate = File.join(dir, name)
        return candidate if File.file?(candidate) && File.executable?(candidate)
      end
    end
    nil
  end

  def extensions(pathext)
    list = pathext.split(";").reject(&:empty?)
    list.empty? ? WINDOWS_EXTENSIONS : list
  end

  # The toolchain commands that are not on PATH.
  def missing(**options)
    COMMANDS.reject { |command| find(command, **options) }
  end

  # Runs a command and returns [stdout, stderr, status]. On timeout the whole
  # process group is killed and TimeoutError is raised with the command's stderr.
  def run(*command, chdir:, input: "", timeout: TIMEOUT)
    group = Gem.win_platform? ? { new_pgroup: true } : { pgroup: true }
    Open3.popen3(*command, chdir: chdir, **group) do |stdin, stdout, stderr, wait|
      readers = [stdout, stderr].map { |io| Thread.new { io.read } }
      write_input(stdin, input)
      unless wait.join(timeout)
        kill(wait.pid)
        wait.join
        raise TimeoutError, "#{command.join(' ')} timed out after #{timeout}s\n#{readers[1].value}"
      end
      [readers[0].value, readers[1].value, wait.value]
    end
  end

  def write_input(stdin, input)
    stdin.write(input)
  rescue Errno::EPIPE
    nil
  ensure
    stdin.close
  end

  def kill(pid)
    Process.kill("KILL", Gem.win_platform? ? pid : -pid)
  rescue Errno::ESRCH
    nil
  end

  # Included in example groups that need Lean.
  module Helpers
    # Skips the example when Lean is missing, or fails it when Lean is required.
    def require_lean!
      missing = LeanToolchain.missing
      return if missing.empty?

      message = "Lean toolchain not on PATH (missing: #{missing.join(', ')})"
      raise message if LeanToolchain.required?

      skip message
    end

    # Runs `lake` from the repository root and fails with its output unless it succeeds.
    def run_lake(*args, input: "", timeout: LeanToolchain::TIMEOUT)
      lake = LeanToolchain.find("lake")
      output, errors, status = LeanToolchain.run(lake, *args, chdir: root, input: input, timeout: timeout)
      expect(status).to be_success, "lake #{args.join(' ')} failed\n#{output}#{errors}"
      output
    end
  end
end
