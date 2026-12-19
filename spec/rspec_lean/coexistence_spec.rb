# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# Helper to stage two separate gem load paths that each ship lib/rspec_lean.
module AdapterCoexistenceHelper
  module_function

  def stage_gems(root, tmpdir)
    rspec_lib = File.join(tmpdir, "rspec-lean/lib")
    minitest_lib = File.join(tmpdir, "minitest-lean/lib")
    [rspec_lib, minitest_lib].each { |dir| copy_shared(root, dir) }
    FileUtils.cp_r(File.join(root, "lib/rspec"), rspec_lib)
    FileUtils.cp_r(File.join(root, "lib/minitest"), minitest_lib)
    [rspec_lib, minitest_lib]
  end

  def copy_shared(root, dest_lib)
    FileUtils.mkdir_p(dest_lib)
    FileUtils.cp(File.join(root, "lib/rspec_lean.rb"), dest_lib)
    FileUtils.cp_r(File.join(root, "lib/rspec_lean"), dest_lib)
    # Both gems ship the pinned toolchain next to lib, where the prover reads it.
    FileUtils.cp(File.join(root, "lean-toolchain"), File.dirname(dest_lib))
  end

  def load_path_flags(root, extra_libs)
    repo_lib = File.join(root, "lib")
    (extra_libs + $LOAD_PATH.reject { |path| path == repo_lib }).map { |path| "-I#{path}" }
  end

  def subprocess_script
    <<~RUBY
      require "rspec/lean"
      require "minitest/lean"
      class Calculator; def increment(value) = value + 1; end
      RSpecLean.configuration.verifier = ->(_spec) { RSpecLean::Result.proved }
      group = RSpec.describe(Calculator) { prove(:increment, value: Integer) { |value| raise value.to_s } }
      abort("rspec proof failed") unless group.run(RSpec::Core::NullReporter)
      host = Class.new { include Minitest::Assertions; attr_accessor :assertions; def initialize = (@assertions = 0) }.new
      host.assert_proof(Calculator, :increment, value: Integer) { |value| raise value.to_s }
      abort("minitest proof failed") unless host.assertions == 1
      puts $LOADED_FEATURES.grep(%r{/rspec_lean\\.rb\\z}).size
    RUBY
  end
end

RSpec.describe "RSpec and Minitest adapter coexistence" do
  it "loads shared code once without constant redefinition warnings when both gems are on the load path" do
    root = File.expand_path("../..", __dir__)
    clean_env = ENV.slice("PATH", "HOME", "TMPDIR", "GEM_HOME", "GEM_PATH")
    stdout, stderr, status = Dir.mktmpdir do |tmpdir|
      flags = AdapterCoexistenceHelper.load_path_flags(root, AdapterCoexistenceHelper.stage_gems(root, tmpdir))
      Open3.capture3(clean_env, RbConfig.ruby, *flags, "-e", AdapterCoexistenceHelper.subprocess_script,
                     unsetenv_others: true)
    end

    expect(status.success?).to be(true), "stderr: #{stderr}"
    expect(stderr).not_to include("already initialized constant")
    expect(stdout.strip).to eq("1")
  end
end

RSpec.describe "Adapter version alignment" do
  it "ships the same version for both adapters and shared code" do
    require "minitest/lean"
    expect(RSpec::Lean::VERSION).to eq(RSpecLean::VERSION)
    expect(Minitest::Lean::VERSION).to eq(RSpecLean::VERSION)
  end

  %w[rspec minitest].each do |adapter|
    it "rejects mismatched shared code when loading #{adapter}" do
      Dir.mktmpdir do |dir|
        root = File.expand_path("../..", __dir__)
        libs = AdapterCoexistenceHelper.stage_gems(root, dir)
        libs.reverse! if adapter == "rspec"
        file = File.join(libs.first, "rspec_lean/version.rb")
        File.write(file, File.read(file).sub(RSpecLean::VERSION, "999.0.0"))
        flags = AdapterCoexistenceHelper.load_path_flags(root, libs)
        env = ENV.slice("PATH", "HOME", "TMPDIR", "GEM_HOME", "GEM_PATH")
        _, error, status = Open3.capture3(env, RbConfig.ruby, *flags, "-r#{adapter}/lean", "-e", "",
                                          unsetenv_others: true)
        expect(status).not_to be_success
        expect(error).to include("RSpecLean::Error", "#{adapter}-lean", "999.0.0")
      end
    end
  end
end
