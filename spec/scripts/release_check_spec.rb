# frozen_string_literal: true

require "json"
require_relative "../support/release_scripts"

RSpec.shared_context "with a release repository" do
  around do |example|
    Dir.mktmpdir do |dir|
      @repo = ReleaseRepository.new(dir)
      example.run
    end
  end

  def plan(**)
    out, err, status = @repo.check(**)
    [status.success? ? ReleaseScripts.outputs(out) : nil, err]
  end
end

RSpec.describe "scripts/release-check.sh" do
  include_context "with a release repository"

  it "plans both gems and a new tag for an unreleased version" do
    expect(plan.first).to include("version" => "1.2.3", "tag" => "v1.2.3", "tag_action" => "create",
                                  "publish_rspec_lean" => "true", "publish_minitest_lean" => "true")
  end

  it "fails when RubyGems.org cannot be read" do
    result, err = plan(answers: { "rspec-lean" => { status: 503 }, "minitest-lean" => { status: 404 } })
    expect(result).to be_nil
    expect(err).to include("HTTP 503")
  end
end

RSpec.describe "scripts/release-check.sh with an existing tag" do
  include_context "with a release repository"

  it "keeps an annotated tag on the release commit after a partial success" do
    @repo.push_tag("-a", "-m", "v1.2.3")
    expect(plan(rspec: true).first)
      .to include("tag_action" => "keep", "publish_rspec_lean" => "false", "publish_minitest_lean" => "true")
  end

  it "releases nothing, without failing, when the tag is on another commit" do
    @repo.push_tag
    @repo.commit_later
    result, err = plan(minitest: true)
    expect(result).to include("needed" => "false", "tag_action" => "none", "publish_minitest_lean" => "false")
    expect(err).to include("::warning::v1.2.3 points to")
  end

  it "reads the peeled commit of an annotated tag whatever the order of the listing" do
    @repo.push_tag("-a", "-m", "v1.2.3")
    expect(plan(rspec: true, reversed_listing: true).first).to include("tag_action" => "keep")
  end

  it "reads a lightweight tag" do
    @repo.push_tag
    expect(plan(rspec: true).first).to include("tag_action" => "keep")
  end
end

RSpec.describe "scripts/release-check.sh when the plan is blocked" do
  include_context "with a release repository"

  it "reports blocked in a summary note, and still succeeds, on the check path" do
    @repo.push_tag
    @repo.commit_later
    summary = File.join(@repo.fake, "summary.md")
    result, = plan(minitest: true, env: { "GITHUB_STEP_SUMMARY" => summary })
    expect(result).to include("blocked" => "true", "needed" => "false")
    expect(File.read(summary)).to include("**Release blocked.**", "Re-run the release run of", "Bump Version")
  end

  it "fails on the recheck path when blocked, with the recovery message, and prints the plan" do
    @repo.push_tag
    @repo.commit_later
    out, err, status = @repo.check(minitest: true, args: ["--fail-if-blocked"])
    expect(status).not_to be_success
    expect(out).to include("blocked=true")
    expect(err).to include("::error::v1.2.3 points to", "Re-run the release run of", "Bump Version")
  end

  it "does not fail the recheck path when nothing is blocked" do
    expect(plan(args: ["--fail-if-blocked"]).first).to include("blocked" => "false", "tag_action" => "create")
    @repo.push_tag
    expect(plan(rspec: true, args: ["--fail-if-blocked"]).first).to include("tag_action" => "keep")
  end
end

RSpec.describe "scripts/release-check.sh options and notes" do
  include_context "with a release repository"

  it "writes no summary note when nothing is blocked" do
    summary = File.join(@repo.fake, "summary.md")
    plan(env: { "GITHUB_STEP_SUMMARY" => summary })
    expect(File.exist?(summary)).to be(false)
  end

  it "rejects an unknown option" do
    _, err, status = @repo.check(args: ["--force"])
    expect(status.exitstatus).to eq(2)
    expect(err).to include("usage:")
  end
end
