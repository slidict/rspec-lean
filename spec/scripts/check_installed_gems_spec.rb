# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "shellwords"
require "tmpdir"
require_relative "../support/lean_toolchain"

# Stages the script separately from the real built gems and external commands.
module InstalledGemScript
  ROOT = File.expand_path("../..", __dir__)
  SCRIPT = "scripts/check-installed-gems.sh"

  GEM_STUB = <<~SH
    #!/bin/sh
    case "$1" in
      install) exit 0 ;;
      list) printf '%s\\n' minitest-lean minitest ;;
      *) exit 2 ;;
    esac
  SH

  RUBY_STUB = <<~SH.freeze
    #!/bin/sh
    if [ "$1" = cases.rb ]; then
      printf '%s\\n' '16 runs, 16 assertions, 0 failures, 0 errors, 0 skips'
    else
      exec #{Shellwords.escape(RbConfig.ruby)} "$@"
    fi
  SH

  def stage_checkout(dir)
    [SCRIPT, "lib/rspec_lean/version.rb"].each do |file|
      FileUtils.mkdir_p(File.join(dir, File.dirname(file)))
      FileUtils.cp(File.join(ROOT, file), File.join(dir, file))
    end
  end

  def run_without_lean(required)
    Dir.mktmpdir do |dir|
      stage_checkout(dir)
      FileUtils.mkdir_p(File.join(dir, "pkg"))
      FileUtils.touch(File.join(dir, "pkg/minitest-lean-#{RSpecLean::VERSION}.gem"))
      bin = File.join(dir, "bin")
      make_stub_path(bin)
      env = { "PATH" => bin, "RSPEC_LEAN_REQUIRE_LEAN" => required }
      Open3.capture3(env, File.join(bin, "sh"), File.join(dir, SCRIPT), "minitest-lean")
    end
  end

  def make_stub_path(bin)
    FileUtils.mkdir_p(bin)
    %w[sh env dirname mktemp mkdir cat grep rm].each do |command|
      FileUtils.ln_s(LeanToolchain.find(command), File.join(bin, command))
    end
    File.write(File.join(bin, "gem"), GEM_STUB, perm: 0o700)
    File.write(File.join(bin, "ruby"), RUBY_STUB, perm: 0o700)
  end
end

RSpec.describe "scripts/check-installed-gems.sh arguments" do
  include InstalledGemScript

  it "rejects an unknown gem name with usage" do
    script = File.join(InstalledGemScript::ROOT, InstalledGemScript::SCRIPT)
    _, err, status = Open3.capture3("sh", script, "unknown")
    expect(status.exitstatus).to eq(2)
    expect(err).to include("Usage:", "rspec-lean|minitest-lean")
  end

  it "reports a missing built gem before attempting an install" do
    Dir.mktmpdir do |dir|
      stage_checkout(dir)
      _, err, status = Open3.capture3("sh", File.join(dir, InstalledGemScript::SCRIPT), "rspec-lean")
      expect(status).not_to be_success
      expect(err).to include("missing pkg/rspec-lean-#{RSpecLean::VERSION}.gem", "bundle exec rake build")
    end
  end
end

RSpec.describe "scripts/check-installed-gems.sh without Lean" do
  include InstalledGemScript

  it "runs the ordinary cases and skips the proofs by default" do
    out, err, status = run_without_lean(nil)
    expect(status).to be_success, err
    expect(out).to include("passes all 16 cases", "skipped: lean not found")
  end

  it "fails when Lean is required" do
    out, err, status = run_without_lean("1")
    expect(status.exitstatus).to eq(1)
    expect(out).to include("passes all 16 cases")
    expect(err).to include("lean not found (RSPEC_LEAN_REQUIRE_LEAN=1)")
  end
end
