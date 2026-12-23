# frozen_string_literal: true

require "json"
require "rbconfig"
require "tmpdir"
require_relative "lean_toolchain"

# Runs a Ruby process with only the repository's lib and the installed gems on
# the load path, outside Bundler, so it loads exactly what it requires.
module IntegrationProcess
  ROOT = File.expand_path("../..", __dir__)
  FIXTURES = File.join(ROOT, "spec/fixtures/integration")
  # Run with the fixture directory as its argument.
  SHARED = <<~'RUBY'
    require "json"
    require "rspec_lean"
    require File.join(ARGV[0], "calculators.rb")
    RSpecLean.configure do |config|
      config.lean = ENV.fetch("INTEGRATION_LEAN", config.lean)
      config.timeout = Float(ENV.fetch("INTEGRATION_TIMEOUT", config.timeout))
    end
    fixture = File.join(ARGV[0], "rspec_proofs.rb")
    lines = File.readlines(fixture)
    labels = %w[IntegrationCalculator#distance OffByOneCalculator#increment TrappedDistance#distance
                EarlyReturnDistance#distance ClassMethodCalculator.shift ClassMethodCalculator.difference
                ModuleFunctionCalculator.clamp_nonneg WrongKeywordCalculator.difference
                IntegrationList#doubled TripledList#doubled EmptyTrapList#total DestructiveList#doubled]
    results = labels.to_h do |label|
      singleton = label.include?(".")
      name, method = label.split(singleton ? "." : "#", 2)
      target = Object.const_get(name)
      group = lines.index { |text| text.start_with?("RSpec.describe #{name} do") }
      selector = singleton ? %(".#{method}") : ":#{method}"
      line = lines.each_index.find { |index| index > group && lines[index].include?("prove #{selector},") } + 1
      owner = singleton ? target.singleton_class : target
      parameters = owner.public_instance_method(method).parameters.to_h do |_, param|
        [param, param == :xs ? [Integer] : Integer]
      end
      spec = RSpecLean::Specification.new(target:, method_name: method.to_sym, parameters:, body: proc {},
                                          syntax: :rspec, location: [fixture, line],
                                          kind: singleton ? :singleton : :instance)
      result = RSpecLean.verify(spec)
      [label, [result.status, result.reason&.to_s]]
    end
    puts JSON.generate(results:, loaded: [defined?(RSpec::Core), defined?(Minitest)].compact)
  RUBY

  module_function

  def load_path_flags
    repo_lib = File.join(ROOT, "lib")
    [repo_lib, *$LOAD_PATH.reject { |path| path == repo_lib }].map { |path| "-I#{path}" }
  end

  # Unsets every other variable, so the child sees only these.
  def environment(extra = {})
    ENV.keys.to_h { |name| [name, nil] }
       .merge(ENV.slice("PATH", "HOME", "TMPDIR", "GEM_HOME", "GEM_PATH"), extra)
  end

  # A stand-in Lean executable that runs a shell script.
  def fake_lean(dir, name, script)
    path = File.join(dir, name)
    File.write(path, "#!/bin/sh\n#{script}\n", perm: 0o700)
    path
  end

  # Runs args with the clean load path from an empty directory, so no .rspec
  # applies. LeanToolchain.run kills the process tree after its timeout.
  def run(*args, env: {})
    Dir.mktmpdir do |dir|
      LeanToolchain.run(environment(env), RbConfig.ruby, *load_path_flags, *args, chdir: dir)
    end
  end

  # RSpec only: { "description" => [status, exception class, message] }.
  def rspec(env: {})
    Dir.mktmpdir do |dir|
      out = File.join(dir, "result.json")
      script = "require 'rspec/core'; exit RSpec::Core::Runner.run(ARGV)"
      _, stderr, = run("-e", script, File.join(FIXTURES, "rspec_proofs.rb"), "--format", "json", "--out", out, env:)
      raise "RSpec did not report results: #{stderr}" unless File.exist?(out)

      JSON.parse(File.read(out)).fetch("examples").to_h do |example|
        exception = example["exception"] || {}
        [example.fetch("full_description"), [example.fetch("status"), exception["class"], exception["message"]]]
      end
    end
  end

  # Minitest only: { "test name" => "." | "F" | "E" | "S" } and the full output.
  def minitest(env: {})
    stdout, stderr, = run(File.join(FIXTURES, "minitest_proofs.rb"), "-v", env:)
    results = stdout.scan(/^IntegrationProofTest#(\w+) = [\d.]+ s = (\S)$/).to_h
    [results, stdout + stderr]
  end

  # rspec_lean only: verifies the RSpec fixture's declarations, read as source,
  # without loading either framework. The Minitest fixture cannot serve here:
  # its test class is a Minitest::Test, which resolves only once Minitest is
  # loaded. Returns each status and the loaded frameworks.
  def shared(env: {})
    stdout, stderr, status = run("-e", SHARED, FIXTURES, env:)
    raise "rspec_lean process failed: #{stderr}" unless status.success?

    JSON.parse(stdout)
  end
end
