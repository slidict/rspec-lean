# frozen_string_literal: true

require "fileutils"
require "open3"
require "shellwords"
require "tmpdir"
require "yaml"

# Reads the workflow files.
module Workflows
  ROOT = File.expand_path("..", __dir__)

  SAME_STEPS = "release.yml's test job must run exactly ci.yml's lean checks followed by the built gem checks. " \
               "Change release.yml in the same change as the ci.yml lean job."
  GEM_CHECKS = ["bundle exec rake build",
                "sh scripts/check-installed-gems.sh rspec-lean",
                "sh scripts/check-installed-gems.sh minitest-lean"].freeze

  module_function

  def load(name) = YAML.load_file(File.join(ROOT, ".github/workflows", name))

  def jobs(name) = load(name).fetch("jobs")

  # YAML reads the `on:` key as true.
  def triggers(name) = load(name).fetch(true)

  def runs(job) = job.fetch("steps").filter_map { |step| step["run"] }.join("\n")

  def uses(name) = jobs(name).values.flat_map { |job| job.fetch("steps").filter_map { |step| step["uses"] } }

  # Runs a step's script in bash with a temporary HOME. Exits before the script if bash did not receive that
  # HOME (WSL's bash on Windows does not inherit it), so the script never touches the real home directory.
  def run_in_home(script, home, env)
    guard = %([ "$HOME" = #{home.shellescape} ] || { echo "HOME was not passed to bash" >&2; exit 97; })
    Open3.capture2e(env.merge("HOME" => home), "bash", "-c", "#{guard}\n#{script}")
  end
end

RSpec.describe "release.yml triggers and permissions" do
  let(:jobs) { Workflows.jobs("release.yml") }

  it "starts only from pushes to main or a manual run, never from other branches or pull requests" do
    expect(Workflows.triggers("release.yml")).to eq("push" => { "branches" => ["main"] }, "workflow_dispatch" => nil)
    expect(Workflows.runs(jobs.fetch("check"))).to include('"$GITHUB_REF" != refs/heads/main')
  end

  it "grants id-token: write only to the publishing job in the release environment" do
    expect(Workflows.load("release.yml").fetch("permissions")).to eq({})
    expect(jobs.select { |_, job| job.dig("permissions", "id-token") == "write" }.keys).to eq(["release"])
    expect(jobs.fetch("release")).to include("environment" => "release", "needs" => %w[check test])
  end
end

RSpec.describe "release.yml publishing" do
  let(:jobs) { Workflows.jobs("release.yml") }
  let(:steps) { jobs.fetch("release").fetch("steps") }

  it "plans with the tested scripts, then builds both gems" do
    expect(Workflows.runs(jobs.fetch("check"))).to include('bash scripts/release-check.sh "$GITHUB_SHA"')
    expect(Workflows.runs(jobs.fetch("release")))
      .to include("bash scripts/release-check.sh", "gem build rspec-lean.gemspec", "gem build minitest-lean.gemspec")
  end

  it "publishes each gem through trusted publishing only when the plan says so" do
    %w[rspec-lean minitest-lean].each do |gem|
      push = steps.find { |step| step["run"] == %(bash scripts/push-gem.sh #{gem} "$VERSION") }
      credentials = steps[steps.index(push) - 1]
      expect([push["if"], credentials["if"]]).to all(eq("steps.plan.outputs.publish_#{gem.tr('-', '_')} == 'true'"))
      expect(credentials["uses"]).to start_with("rubygems/configure-rubygems-credentials@")
    end
  end

  it "pushes the tag only when the plan creates it, before publishing" do
    tag = steps.find { |step| step["name"] == "Push release tag" }
    expect(tag["if"]).to eq("steps.plan.outputs.tag_action == 'create'")
    expect(steps.index(tag)).to be < steps.index { |step| step["uses"]&.start_with?("rubygems/") }
  end
end

RSpec.describe "release.yml RubyGems credentials between pushes" do
  let(:steps) { Workflows.jobs("release.yml").fetch("release").fetch("steps") }

  it "clears rspec-lean's RubyGems key after its push, before minitest-lean's credentials" do
    index = ->(gem) { steps.index { |step| step["run"] == %(bash scripts/push-gem.sh #{gem} "$VERSION") } }
    clear = steps.index { |step| step["name"] == "Clear rspec-lean's RubyGems key" }
    expect(clear).to eq(index.call("rspec-lean") + 1)
    expect(clear).to eq(index.call("minitest-lean") - 2)
    expect(steps[clear]["if"]).to eq("steps.plan.outputs.publish_rspec_lean == 'true'")
    run = steps[clear]["run"]
    expect(run).to include('rm -f "$HOME/.gem/credentials"', 'echo "$name=" >> "$GITHUB_ENV"')
    expect(run).to include("for name in RUBYGEMS_API_KEY BUNDLE_GEM__PUSH_KEY GEM_HOST_API_KEY; do")
  end

  it "removes the credentials file and empties the key variables without printing the key" do
    skip "runs the step with a temporary HOME, which WSL's bash would not receive" if Gem.win_platform?
    run = steps.find { |step| step["name"] == "Clear rspec-lean's RubyGems key" }.fetch("run")
    Dir.mktmpdir do |home|
      FileUtils.mkdir_p(File.join(home, ".gem"))
      File.write(File.join(home, ".gem/credentials"), "---\n:rubygems_api_key: secret-key\n")
      env = { "GITHUB_ENV" => File.join(home, "github_env"), "GEM_HOST_API_KEY" => "secret-key" }
      output, status = Workflows.run_in_home(run, home, env)
      expect(status).to be_success, output
      expect(output).not_to include("secret-key")
      expect(File).not_to exist(File.join(home, ".gem/credentials"))
      expect(File.read(env.fetch("GITHUB_ENV"))).to eq("RUBYGEMS_API_KEY=\nBUNDLE_GEM__PUSH_KEY=\nGEM_HOST_API_KEY=\n")
    end
  end
end

RSpec.describe "release.yml Lean gate" do
  let(:jobs) { Workflows.jobs("release.yml") }
  let(:test_job) { jobs.fetch("test") }
  let(:steps) { test_job.fetch("steps") }

  it "installs the pinned Lean and runs what ci.yml's lean job runs, with Lean required" do
    lean = Workflows.jobs("ci.yml").fetch("lean")
    install = steps.find { |step| step["name"] == "Install Lean" }
    ci_steps = lean.fetch("steps")
    ci_install = ci_steps.find { |step| step["name"] == "Install Lean" }
    expect(install.slice("env", "run")).to eq(ci_install.slice("env", "run"))
    expect(test_job["env"]).to eq(lean["env"])
    expect(test_job["env"]).to include("RSPEC_LEAN_REQUIRE_LEAN" => "1", "RSPEC_LEAN_TIMEOUT" => "180")
    expect(test_job["timeout-minutes"]).to eq(lean["timeout-minutes"])
    ci_checks = ci_steps.drop(ci_steps.index(ci_install) + 1)
    gem_checks = Workflows::GEM_CHECKS.map { |command| { "run" => command } }
    expect(steps.drop(steps.index(install) + 1)).to eq(ci_checks + gem_checks), Workflows::SAME_STEPS
  end

  it "runs Lean and the tests in a read-only job with no environment, before the release job" do
    expect(test_job).to include("needs" => "check", "if" => "needs.check.outputs.needed == 'true'",
                                "permissions" => { "contents" => "read" })
    expect(test_job).not_to include("environment")
    expect(jobs.fetch("release")["needs"]).to eq(%w[check test])
  end
end

RSpec.describe "release.yml Lean gate steps" do
  let(:test_job) { Workflows.jobs("release.yml").fetch("test") }

  it "builds with --wfail and runs both suites and both proof examples" do
    script = Workflows.runs(test_job)
    expect(script).to include("lake build --wfail", "bundle exec rspec\n", "bundle exec rake test",
                              "bundle exec rspec examples/spec/calculator_proof_spec.rb",
                              "bundle exec ruby -Ilib examples/test/calculator_proof_test.rb")
  end

  it "builds then checks both installed gems at the end of the read-only test job" do
    commands = test_job.fetch("steps").last(3).map { |step| step["run"] }
    expect(commands).to eq(Workflows::GEM_CHECKS)
  end
end

RSpec.describe "release.yml Ruby for the release checks" do
  let(:jobs) { Workflows.jobs("release.yml") }

  %w[check release].each do |name|
    it "runs the #{name} job's release check on the pinned Ruby, after ruby/setup-ruby" do
      steps = jobs.fetch(name).fetch("steps")
      ruby = steps.index { |step| step["uses"]&.start_with?("ruby/setup-ruby@") }
      check = steps.index { |step| step["run"]&.include?("scripts/release-check.sh") }
      expect([ruby, check]).to all(be_an(Integer))
      expect(ruby).to be < check
      expect(steps[ruby]["if"]).to be_nil
      expect(steps[ruby].dig("with", "ruby-version")).to eq("4.0")
    end
  end
end

RSpec.describe "release.yml blocked releases" do
  let(:jobs) { Workflows.jobs("release.yml") }

  it "lets the check job report blocked and write only a note, not fail" do
    expect(jobs.fetch("check").fetch("outputs")).to include("blocked" => "${{ steps.plan.outputs.blocked }}")
    expect(Workflows.runs(jobs.fetch("check"))).to include('bash scripts/release-check.sh "$GITHUB_SHA"')
    expect(Workflows.runs(jobs.fetch("check"))).not_to include("--fail-if-blocked")
  end

  it "fails the release job's recheck when the tag is on another commit" do
    recheck = jobs.fetch("release").fetch("steps").find { |step| step["name"] == "Recheck what to release" }
    expect(recheck["run"]).to include('bash scripts/release-check.sh "$GITHUB_SHA" --fail-if-blocked')
  end

  it "runs the draft job only after the check job, as the notes jobs do" do
    expect(jobs.fetch("draft")["needs"]).to eq("check")
    expect(jobs.fetch("check-notes")["needs"]).to include("check", "draft")
  end
end

RSpec.describe "release.yml release job" do
  let(:jobs) { Workflows.jobs("release.yml") }

  it "leaves the release job with no Lean, no tests, no bundler cache and a timeout" do
    release = jobs.fetch("release")
    script = Workflows.runs(release)
    expect(script).not_to match(/\blake\b|\belan\b|lean --version|bundle exec|\brake\b/)
    expect(release.fetch("steps").map { |step| step["name"] }).not_to include("Install Lean", "Test both gems")
    expect(release.fetch("steps").filter_map { |step| step.dig("with", "bundler-cache") }).to all(be(false))
    expect(release.fetch("steps").any? { |step| step["uses"]&.start_with?("actions/download-artifact") }).to be(false)
    # Worst case of the RubyGems.org retries is about 14 minutes (see the comment in release.yml).
    expect(release["timeout-minutes"]).to be >= 30
    expect(release["permissions"]).to eq("contents" => "write", "id-token" => "write")
  end
end

RSpec.describe "bump-version.yml" do
  it "bumps the single version source, then tests and builds both gems before opening the pull request" do
    script = Workflows.runs(Workflows.jobs("bump-version.yml").fetch("bump-version"))
    expect(script).to include('bash scripts/bump-version-files.sh "$CURRENT" "$NEXT"', "lib/rspec_lean/version.rb",
                              "bundle exec rspec", "bundle exec rake test", "for gem in rspec-lean minitest-lean",
                              'gem build "$gem.gemspec"', "git add lib/rspec_lean/version.rb Gemfile.lock",
                              "gh pr create")
  end
end

RSpec.describe "Workflow actions" do
  it "pins every action to a full commit SHA" do
    actions = %w[ci.yml release.yml bump-version.yml].flat_map { |name| Workflows.uses(name) }
    expect(actions).to all(match(%r{\A[\w.-]+/[\w.-]+@\h{40}\z}))
  end
end

RSpec.describe "ci.yml installed gems" do
  let(:jobs) { Workflows.jobs("ci.yml") }
  let(:job) { jobs.fetch("installed-gems") }
  let(:steps) { job.fetch("steps") }
  let(:check) { "sh scripts/check-installed-gems.sh ${{ matrix.gem }}" }

  it "checks both built gems on the oldest, Prism 1.x, and newest Ruby versions in CI" do
    matrix_rubies = jobs.fetch("test").dig("strategy", "matrix", "ruby")
    oldest, newest = matrix_rubies.minmax_by { |version| Gem::Version.new(version) }
    entries = job.dig("strategy", "matrix", "include")
    expect(matrix_rubies.map(&:to_s)).to all(match(/\A\d+(?:\.\d+)*\z/)), "CI Ruby versions must be numeric"
    expect(job.dig("strategy", "matrix").keys).to eq(["include"])
    %w[rspec-lean minitest-lean].each do |gem|
      expect(entries).to include({ "gem" => gem, "ruby" => oldest, "prism_version" => "" },
                                 { "gem" => gem, "ruby" => newest, "prism_version" => ">= 2.3, < 3" })
      prism1 = entries.select { |entry| entry["gem"] == gem && entry["prism_version"]&.start_with?("~> 1.") }
      expect(prism1.size).to eq(1)
      expect(matrix_rubies).to include(prism1.first["ruby"])
    end
  end
end

RSpec.describe "ci.yml installed gems steps" do
  let(:jobs) { Workflows.jobs("ci.yml") }
  let(:job) { jobs.fetch("installed-gems") }
  let(:steps) { job.fetch("steps") }
  let(:check) { "sh scripts/check-installed-gems.sh ${{ matrix.gem }}" }

  it "uses the matrix Ruby version, builds first, and installs Lean" do
    ruby_setup = steps.find { |step| step["uses"]&.start_with?("ruby/setup-ruby@") }
    expect(ruby_setup.dig("with", "ruby-version")).to eq("${{ matrix.ruby }}")
    commands = steps.filter_map { |step| step["run"] }
    expect(commands.index("bundle exec rake build")).to be < commands.index(check)
    expect(steps.find { |step| step["run"] == check }.fetch("env"))
      .to include("RSPEC_LEAN_REQUIRE_LEAN" => "1", "RSPEC_LEAN_PRISM_VERSION" => "${{ matrix.prism_version }}")
    install = steps.find { |step| step["name"] == "Install Lean" }
    expect(install).to be_a(Hash).and eq(jobs.fetch("lean").fetch("steps").find { |s| s["name"] == "Install Lean" })
    expect(steps.index(install)).to be < steps.index { |step| step["run"] == check }
    expect(job.fetch("env")).to include("RSPEC_LEAN_TIMEOUT" => "180")
  end
end

RSpec.describe "ci.yml oldest Prism" do
  let(:jobs) { Workflows.jobs("ci.yml") }
  let(:job) { jobs.fetch("oldest-prism") }
  let(:steps) { job.fetch("steps") }

  it "runs on Ruby 3.3 with the oldest Prism Gemfile, latest Bundler, --prefer-local, and Lean required" do
    expect(job.fetch("env")).to include("BUNDLE_GEMFILE" => ".github/gemfiles/oldest-prism.Gemfile",
                                        "RSPEC_LEAN_REQUIRE_LEAN" => "1", "RSPEC_LEAN_TIMEOUT" => "180")
    ruby_setup = steps.find { |step| step["uses"]&.start_with?("ruby/setup-ruby@") }
    expect(ruby_setup.fetch("with")).to include("ruby-version" => "3.3", "bundler" => "latest")
    expect(steps.map { |step| step["run"] }).to include("bundle install --prefer-local")
    gemfile = File.read(File.join(Workflows::ROOT, ".github/gemfiles/oldest-prism.Gemfile"))
    expect(gemfile).to include('gem "prism", "0.19.0"', 'gem "minitest", ">= 5.0", "< 6"')
    expect(File.read(File.join(Workflows::ROOT, ".gitignore")))
      .to include("/.github/gemfiles/oldest-prism.Gemfile.lock")
  end

  it "verifies that Prism 0.19.0 is loaded before installing Lean" do
    verify = steps.find { |step| step["name"] == "Verify Prism 0.19.0 is loaded" }
    expected = "bundle exec ruby -rprism -e " \
               "'abort \"Expected prism 0.19.0, got \#{Prism::VERSION}\" unless Prism::VERSION == \"0.19.0\"'"
    expect(verify["run"].strip).to eq(expected)
    expect(steps.index(verify)).to be < steps.index { |step| step["name"] == "Install Lean" }
  end
end

RSpec.describe "ci.yml oldest Prism steps" do
  let(:jobs) { Workflows.jobs("ci.yml") }
  let(:job) { jobs.fetch("oldest-prism") }
  let(:steps) { job.fetch("steps") }

  it "installs the same Lean and runs unit tests, examples and built gem checks" do
    install = steps.find { |step| step["name"] == "Install Lean" }
    expect(install).to be_a(Hash).and eq(jobs.fetch("lean").fetch("steps").find { |s| s["name"] == "Install Lean" })
    expect(Workflows.runs(job)).to include(
      "lake build --wfail", "bundle exec rspec\n", "bundle exec rake test",
      "examples/spec/calculator_spec.rb", "examples/test/calculator_test.rb",
      "examples/spec/calculator_proof_spec.rb", "examples/test/calculator_proof_test.rb", "bundle exec rake build"
    )
  end
end

RSpec.describe "ci.yml oldest Prism installed gems" do
  let(:steps) { Workflows.jobs("ci.yml").fetch("oldest-prism").fetch("steps") }

  it "pins Prism 0.19.0 for both gems and Minitest < 6 for minitest-lean" do
    rspec_check = steps.find { |step| step["run"] == "sh scripts/check-installed-gems.sh rspec-lean" }
    minitest_check = steps.find { |step| step["run"] == "sh scripts/check-installed-gems.sh minitest-lean" }
    expect(rspec_check.fetch("env")).to include("RSPEC_LEAN_PRISM_VERSION" => "0.19.0")
    expect(minitest_check.fetch("env")).to include("RSPEC_LEAN_PRISM_VERSION" => "0.19.0",
                                                   "RSPEC_LEAN_FRAMEWORK_VERSION" => "< 6")
  end
end
