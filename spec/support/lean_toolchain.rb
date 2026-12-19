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
  TIMEOUT = ENV["RSPEC_LEAN_TIMEOUT"].to_s.then { |timeout| timeout.empty? ? 600.0 : Float(timeout) }
  WINDOWS_EXTENSIONS = %w[.COM .EXE .BAT .CMD].freeze
  # Lean source text that leaves a proof unchecked: holes, native evaluation,
  # declarations the kernel trusts, and debug options such as debug.skipKernelTC.
  SOURCE_HOLES = /\b(?:sorry|sorryAx|axiom|stop|admit\w*|extern|implemented_by|unsafe|opaque|native_decide|native|
                  ofReduceBool|ofReduceNat|skipKernelTC)\b|\bdebug\./x
  # Keep custom elaborators and executable commands out of proof sources.
  META_COMMANDS = /\bimport\s+(?:all\s+)?Lean\b|
                   \b(?:elab|elab_rules|run_cmd|run_elab|run_tac|macro|macro_rules|syntax|declare_syntax_cat|
                   initialize|builtin_initialize|meta|notation|infix[lr]?|prefix|postfix|attribute)\b|
                   \#(?:eval|reduce|compile)\b/x
  # Lake settings that pass options to Lean or load native code into it.
  CONFIG_HOLES = /\b(?:leanOptions|moreLeanArgs|weakLeanArgs|moreServerOptions|moreServerArgs|plugins|
                  loadDynlibs|dynlibs|skipKernelTC)\b|\bdebug\./x
  # Prints each declaration of the listed modules with the axioms it uses, one
  # `name<TAB>axiom,axiom` line each. It runs the check `#print axioms` performs
  # (Lean.collectAxioms), which also reaches private declarations that
  # `#print axioms` cannot name.
  AXIOMS_SCRIPT = <<~LEAN
    open Lean Elab Command
    #eval show CommandElabM Unit from do
      let env ← getEnv
      let modules : List Name := [%<modules>s]
      for (name, _) in env.constants.toList do
        if let some idx := env.getModuleIdxFor? name then
          if modules.contains env.header.moduleNames[idx.toNat]! then
            let axioms ← liftCoreM (collectAxioms name)
            IO.println s!"{name}\\t{",".intercalate (axioms.toList.map toString)}"
  LEAN

  # Raised when a command runs past its timeout. The message carries its stderr.
  class TimeoutError < StandardError
    def initialize(command = nil, timeout = nil, stderr = "", default_timeout: false)
      message = command.is_a?(Array) ? timeout_message(command, timeout, stderr, default_timeout) : command
      super(message)
    end

    private

    def timeout_message(command, timeout, stderr, default_timeout)
      args = command.first.is_a?(Hash) ? command.drop(1) : command
      limit = format(" after %<seconds>gs", seconds: timeout) if timeout
      setting = " (RSPEC_LEAN_TIMEOUT)" if default_timeout
      "#{args.join(' ')} timed out#{limit}#{setting}\n#{stderr}"
    end
  end

  module_function

  def required?
    ENV[REQUIRE_VARIABLE] == "1"
  end

  # The full path of an executable on PATH, or nil. On Windows the name is
  # tried with each PATHEXT extension, as the shell does.
  def find(command, path: ENV.fetch("PATH", ""), pathext: ENV.fetch("PATHEXT", ""), windows: Gem.win_platform?)
    names = windows ? windows_names(command, pathext) : [command]
    directories(path, windows).each do |dir|
      found = names.map { |name| File.join(dir, name) }.find { |file| File.file?(file) && File.executable?(file) }
      return found if found
    end
    nil
  end

  def directories(path, windows)
    path.split(windows ? ";" : File::PATH_SEPARATOR).reject(&:empty?)
  end

  def windows_names(command, pathext)
    extensions = pathext.split(";").reject(&:empty?)
    extensions = WINDOWS_EXTENSIONS if extensions.empty?
    extensions.flat_map { |ext| [command + ext, command + ext.downcase] }.uniq
  end

  # The toolchain commands that are not on PATH.
  def missing(**options)
    COMMANDS.reject { |command| find(command, **options) }
  end

  # Runs a command and returns [stdout, stderr, status]. On timeout the whole
  # process tree is killed and TimeoutError is raised with the command's stderr.
  def run(*command, chdir:, input: "", timeout: nil)
    Open3.popen3(*command, chdir: chdir, **process_group) do |stdin, stdout, stderr, wait|
      readers = read_streams(stdout, stderr)
      write_input(stdin, input)
      stop(wait, timeout, command, readers[1])
      [readers[0].value, readers[1].value, wait.value]
    ensure
      cleanup(wait, readers)
    end
  end

  def read_streams(*streams)
    streams.map { |io| Thread.new { io.read } }
  end

  def cleanup(wait, readers)
    kill(wait.pid) unless wait.join(0)
    readers&.each(&:kill)
  end

  def process_group
    Gem.win_platform? ? { new_pgroup: true } : { pgroup: true }
  end

  def stop(wait, timeout, command, errors)
    return if wait.join(timeout || TIMEOUT)

    kill(wait.pid)
    wait.join
    raise TimeoutError.new(command, timeout || TIMEOUT, errors.value, default_timeout: timeout.nil?)
  end

  def write_input(stdin, input)
    stdin.write(input)
  rescue Errno::EPIPE
    nil
  ensure
    stdin.close
  end

  def kill(pid)
    return Process.kill("KILL", -pid) unless Gem.win_platform?

    killed = system("taskkill", "/T", "/F", "/PID", pid.to_s, out: File::NULL, err: File::NULL)
    Process.kill("KILL", pid) unless killed
  rescue Errno::ESRCH
    nil
  end

  # The Lean module names of the .lean files under dir (relative to the `lean` source root).
  def modules(root, dir)
    Dir.glob("#{dir}/**/*.lean", base: File.join(root, "lean")).sort
       .map { |file| file.delete_suffix(".lean").tr("/", ".") }
  end

  # Lean source for AXIOMS_SCRIPT over the given modules.
  def axioms_script(modules)
    names = modules.map { |name| "`#{name}" }.join(", ")
    ["import Lean", *modules.map { |name| "import #{name}" }, format(AXIOMS_SCRIPT, modules: names)].join("\n")
  end

  # Parses the output of axioms_script into { declaration => [axiom, ...] }.
  def parse_axioms(output)
    output.lines(chomp: true).to_h do |line|
      name, used = line.split("\t", 2)
      [name, used.to_s.split(",")]
    end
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
    def run_lake(*args, input: "", timeout: nil)
      lake = LeanToolchain.find("lake")
      output, errors, status = LeanToolchain.run(lake, *args, chdir: root, input: input, timeout: timeout)
      expect(status).to be_success, "lake #{args.join(' ')} failed\n#{output}#{errors}"
      output
    end
  end
end
