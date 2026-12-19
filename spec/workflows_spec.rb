# frozen_string_literal: true

require "yaml"

# Reads the workflow files.
module Workflows
  ROOT = File.expand_path("..", __dir__)

  module_function

  def load(name) = YAML.load_file(File.join(ROOT, ".github/workflows", name))

  def jobs(name) = load(name).fetch("jobs")

  # YAML reads the `on:` key as true.
  def triggers(name) = load(name).fetch(true)

  def runs(job) = job.fetch("steps").filter_map { |step| step["run"] }.join("\n")

  def uses(name) = jobs(name).values.flat_map { |job| job.fetch("steps").filter_map { |step| step["uses"] } }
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
      push = steps.find { |step| step["run"] == %(gem push "#{gem}-$VERSION.gem") }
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

RSpec.describe "release.yml Lean gate" do
  let(:jobs) { Workflows.jobs("release.yml") }
  let(:test_job) { jobs.fetch("test") }
  let(:steps) { test_job.fetch("steps") }

  it "installs the pinned Lean and runs both suites with Lean required, as ci.yml's lean job does" do
    install = steps.find { |step| step["name"] == "Install Lean" }
    test = steps.find { |step| step["name"] == "Test both gems" }
    lean = Workflows.jobs("ci.yml").fetch("lean")
    ci_install = lean.fetch("steps").find { |step| step["name"] == "Install Lean" }
    expect(install.slice("env", "run")).to eq(ci_install.slice("env", "run"))
    expect(test["env"]).to eq("RSPEC_LEAN_REQUIRE_LEAN" => "1")
    expect(test["run"]).to include("lean --version", "lake build", "bundle exec rspec", "bundle exec rake test")
    expect(steps.index(install)).to be < steps.index(test)
    expect(test_job["timeout-minutes"]).to eq(lean["timeout-minutes"])
  end

  it "runs Lean and the tests in a read-only job with no environment, before the release job" do
    expect(test_job).to include("needs" => "check", "if" => "needs.check.outputs.needed == 'true'",
                                "permissions" => { "contents" => "read" })
    expect(test_job).not_to include("environment")
    expect(jobs.fetch("release")["needs"]).to eq(%w[check test])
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
    expect(release["timeout-minutes"]).to eq(15)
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
