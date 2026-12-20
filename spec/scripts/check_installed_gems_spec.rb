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
    if [ -z "${RSPEC_LEAN_TIMEOUT-unset}" ]; then
      echo 'RSPEC_LEAN_TIMEOUT was forwarded empty' >&2
      exit 2
    fi
    case "$1" in
      install)
        printf '%%s\\n' "$*" >> %s
        mkdir -p "$GEM_HOME/bin" && cp "$(dirname "$0")/rspec" "$GEM_HOME/bin/rspec"
        ;;
      list) printf '%%s\\n' %s ;;
      *) exit 2 ;;
    esac
  SH

  RUBY_STUB = <<~SH
    #!/bin/sh
    case "$1" in
      cases.rb) printf '%%s%%s\\n' '  16 runs, 16 assertions, 0 failures, 0 errors, 0 skips' %s ;;
      proof.rb) printf '%%s\\n' '1 run, 1 assertion, 0 failures, 0 errors, 0 skips' ;;
      -e) exec %s -I%s "$@" ;;
      *) exec %s "$@" ;;
    esac
  SH

  RSPEC_STUB = <<~SH
    #!/bin/sh
    case "$3" in
      cases.rb) printf '%%s%%s\\n' '  16 examples, 0 failures' %s ;;
      proof.rb) printf '%%s\\n' '1 example, 0 failures' ;;
      *) exit 2 ;;
    esac
  SH

  def stage_checkout(dir, name = nil)
    [SCRIPT, "lib/rspec_lean/version.rb"].each do |file|
      FileUtils.mkdir_p(File.join(dir, File.dirname(file)))
      FileUtils.cp(File.join(ROOT, file), File.join(dir, file))
    end
    return unless name

    FileUtils.mkdir_p(File.join(dir, "pkg"))
    FileUtils.touch(File.join(dir, "pkg/#{name}-#{RSpecLean::VERSION}.gem"))
  end

  ADAPTER_STUBS = {
    "rspec-lean" => ["rspec/lean.rb", "module RSpec; module Core; module Version; STRING = '3.13.7'; end; end; end\n"],
    "minitest-lean" => ["minitest/lean.rb", "module Minitest; VERSION = '6.1.0'; end\n"]
  }.freeze

  def run_stubbed(name: "minitest-lean", env: {}, **options)
    Dir.mktmpdir do |dir|
      stage_checkout(dir, name)
      bin = make_stub_path(File.join(dir, "bin"), name, **options.except(:lean))
      File.write(File.join(bin, "lean"), "#!/bin/sh\nexit 1\n", perm: 0o700) if options[:lean]
      result = invoke_stub(bin, dir, name, env)
      yield File.readlines("#{dir}/gem.log", chomp: true) if block_given?
      result
    end
  end

  def invoke_stub(bin, dir, name, env)
    Open3.capture3({ "PATH" => bin, "RSPEC_LEAN_REQUIRE_LEAN" => nil }.merge(env),
                   File.join(bin, "sh"), File.join(dir, SCRIPT), name)
  end

  def write_gem_stub(bin, name, other_framework)
    frameworks = ["minitest (6.1.0)", "rspec-core (3.13.7)"]
    frameworks.reverse! if name == "rspec-lean"
    gems = ["#{name} (#{RSpecLean::VERSION})", "prism (1.9.0)", *frameworks.take(other_framework ? 2 : 1)]
    log = Shellwords.escape(File.join(File.dirname(bin), "gem.log"))
    File.write(File.join(bin, "gem"), format(GEM_STUB, log, Shellwords.join(gems)), perm: 0o700)
  end

  def make_stub_path(bin, name, other_framework: false, summary_suffix: "", stderr_warning: nil)
    FileUtils.mkdir_p(bin)
    %w[sh env dirname mktemp mkdir cat grep rm cp tail tr].each do |command|
      FileUtils.ln_s(LeanToolchain.find(command), File.join(bin, command))
    end
    write_gem_stub(bin, name, other_framework)
    stub_lib = write_stub_lib(bin, name, stderr_warning)
    write_test_stubs(bin, summary_suffix, stub_lib)
    bin
  end

  def write_stub_lib(bin, name, stderr_warning)
    stub_lib = File.join(File.dirname(bin), "stub_lib")
    adapter, body = ADAPTER_STUBS.fetch(name)
    adapter_path = File.join(stub_lib, adapter)
    FileUtils.mkdir_p(File.dirname(adapter_path))
    File.write(File.join(stub_lib, "prism.rb"), "module Prism; VERSION = '1.9.0'; end\n")
    warning = stderr_warning ? "warn #{stderr_warning.inspect}\n" : ""
    File.write(adapter_path, "#{warning}#{body}")
    stub_lib
  end

  def write_test_stubs(bin, summary_suffix, stub_lib)
    suffix = Shellwords.escape(summary_suffix)
    ruby = Shellwords.escape(RbConfig.ruby)
    lib = Shellwords.escape(stub_lib)
    File.write(File.join(bin, "ruby"), format(RUBY_STUB, suffix, ruby, lib, ruby), perm: 0o700)
    File.write(File.join(bin, "rspec"), format(RSPEC_STUB, suffix), perm: 0o700)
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
    out, err, status = run_stubbed
    expect(status).to be_success, err
    expect(out).to include("minitest (6.1.0)", "prism (1.9.0)", "passes all 16 cases", "skipped: lean not found")
  end

  it "runs the ordinary RSpec cases and skips the proof" do
    out, err, status = run_stubbed(name: "rspec-lean")
    expect(status).to be_success, err
    expect(out).to include("rspec-core (3.13.7)", "prism (1.9.0)", "passes all 16 cases", "skipped: lean not found")
  end

  it "fails when Lean is required" do
    out, err, status = run_stubbed(env: { "RSPEC_LEAN_REQUIRE_LEAN" => "1" })
    expect(status.exitstatus).to eq(1)
    expect(out).to include("passes all 16 cases")
    expect(err).to include("lean not found (RSPEC_LEAN_REQUIRE_LEAN=1)")
  end

  it "omits an empty timeout from the isolated environment" do
    out, err, status = run_stubbed(env: { "RSPEC_LEAN_TIMEOUT" => "" })
    expect(status).to be_success, err
    expect(out).to include("passes all 16 cases")
  end
end

RSpec.describe "scripts/check-installed-gems.sh version checks" do
  include InstalledGemScript

  it "accepts a loaded Prism version that satisfies RSPEC_LEAN_PRISM_VERSION" do
    gem_calls = nil
    opts = { env: { "RSPEC_LEAN_PRISM_VERSION" => "~> 1.0" }, stderr_warning: "adapter warning" }
    out, err, status = run_stubbed(**opts) { |calls| gem_calls = calls }
    expect(status).to be_success, err
    expect(gem_calls.first).to eq("install --norc --no-document --conservative prism -v ~> 1.0")
    expect(out).to include("ok: loaded prism 1.9.0 with minitest/lean (satisfies ~> 1.0)")
    expect(out).not_to include("adapter warning")
  end

  it "rejects a loaded Prism version that does not satisfy RSPEC_LEAN_PRISM_VERSION" do
    _, err, status = run_stubbed(env: { "RSPEC_LEAN_PRISM_VERSION" => ">= 99" })
    expect(status.exitstatus).to eq(1)
    expect(err).to include("prism 1.9.0 does not satisfy >= 99", "expected loaded prism to satisfy >= 99")
  end

  it "rejects a loaded framework version that does not satisfy RSPEC_LEAN_FRAMEWORK_VERSION" do
    _, err, status = run_stubbed(env: { "RSPEC_LEAN_FRAMEWORK_VERSION" => "< 1" })
    expect(status.exitstatus).to eq(1)
    expect(err).to include("minitest 6.1.0 does not satisfy < 1", "expected loaded minitest to satisfy < 1")
  end

  it "ignores empty RSPEC_LEAN_PRISM_VERSION and RSPEC_LEAN_FRAMEWORK_VERSION" do
    out, err, status = run_stubbed(env: { "RSPEC_LEAN_PRISM_VERSION" => "", "RSPEC_LEAN_FRAMEWORK_VERSION" => "" })
    expect(status).to be_success, err
    expect(out).to include("passes all 16 cases")
  end
end

RSpec.describe "scripts/check-installed-gems.sh failure checks" do
  include InstalledGemScript

  it "fails when the installed gem list includes the other framework" do
    _, err, status = run_stubbed(other_framework: true)
    expect(status.exitstatus).to eq(1)
    expect(err).to include("rspec-core is present in the gem list")
  end

  it "fails when the RSpec gem home also contains Minitest" do
    _, err, status = run_stubbed(name: "rspec-lean", other_framework: true)
    expect(status.exitstatus).to eq(1)
    expect(err).to include("minitest is present in the gem list")
  end

  { "minitest-lean" => ", 3 warnings", "rspec-lean" => ", 1 pending" }.each do |name, summary_suffix|
    it "rejects an unexpected trailing item in the #{name} summary" do
      _, err, status = run_stubbed(name:, summary_suffix:)
      expect(status.exitstatus).to eq(1)
      expect(err).to include(summary_suffix, "expected 16 passing cases")
    end
  end

  it "fails when the violating implementation unexpectedly passes the proof" do
    out, err, status = run_stubbed(lean: true)
    expect(status.exitstatus).to eq(1)
    expect(out).to include("correct implementation passes the proof", "violating implementation passes all 16 cases")
    expect(err).to include("1 run, 1 assertion", "violating implementation: proof unexpectedly passed")
  end
end

RSpec.describe "the installed gem examples in the guide" do
  it "documents the same Ruby blocks the script writes" do
    root = InstalledGemScript::ROOT
    guide = File.read(File.join(root, "docs/installing-built-gems.md")).delete("\r")
    guide = guide.scan(/^```ruby\s*\n(.*?)^```$/m).flatten
    script = File.read(File.join(root, InstalledGemScript::SCRIPT)).delete("\r").scan(/<<'RUBY'\n(.*?)^RUBY$/m).flatten
    normalize = ->(blocks) { blocks.map { |block| block.lines.map(&:rstrip).join("\n").strip } }

    expect(script).not_to be_empty
    expect(normalize.call(guide)).to eq(normalize.call(script))
  end
end
