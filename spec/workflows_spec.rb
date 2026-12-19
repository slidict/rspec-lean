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
    expect(jobs.fetch("release")).to include("environment" => "release", "needs" => "check")
  end
end

RSpec.describe "release.yml publishing" do
  let(:jobs) { Workflows.jobs("release.yml") }
  let(:steps) { jobs.fetch("release").fetch("steps") }

  it "plans with the tested scripts, then tests and builds both gems" do
    expect(Workflows.runs(jobs.fetch("check"))).to include('bash scripts/release-check.sh "$GITHUB_SHA"')
    expect(Workflows.runs(jobs.fetch("release")))
      .to include("bash scripts/release-check.sh", "bundle exec rspec", "bundle exec rake test",
                  "gem build rspec-lean.gemspec", "gem build minitest-lean.gemspec")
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
  let(:steps) { Workflows.jobs("release.yml").fetch("release").fetch("steps") }

  it "installs the pinned Lean and tests both gems with Lean required before building and publishing" do
    install = steps.find { |step| step["name"] == "Install Lean" }
    test = steps.find { |step| step["name"] == "Test both gems" }
    lean = Workflows.jobs("ci.yml").fetch("lean").fetch("steps").find { |step| step["name"] == "Install Lean" }
    expect(install.slice("env", "run")).to eq(lean.slice("env", "run"))
    expect([install["if"], test["if"]]).to all(eq("steps.plan.outputs.needed == 'true'"))
    expect(test["env"]).to eq("RSPEC_LEAN_REQUIRE_LEAN" => "1")
    expect(test["run"]).to include("lake build", "bundle exec rspec", "bundle exec rake test")
    expect(steps.index(install)).to be < steps.index(test)
    expect(steps.index(test)).to be < steps.index { |step| step["name"] == "Build both gems" }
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
