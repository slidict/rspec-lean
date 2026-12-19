# frozen_string_literal: true

require_relative "../support/release_scripts"

RSpec.describe "scripts/release-plan.sh for a new version" do
  include ReleaseScriptHelpers

  it "publishes both gems and creates the tag when neither is published" do
    result, = release_plan(rspec: false, minitest: false)
    expect(publishing(result)).to eq(%w[true create true true])
    expect(result["tag"]).to eq("v1.2.3")
  end

  it "publishes only minitest-lean when rspec-lean is published" do
    expect(publishing(release_plan(rspec: true, minitest: false).first)).to eq(%w[true create false true])
  end

  it "publishes only rspec-lean when minitest-lean is published" do
    expect(publishing(release_plan(rspec: false, minitest: true).first)).to eq(%w[true create true false])
  end

  it "does nothing when both are published" do
    expect(publishing(release_plan(rspec: true, minitest: true).first)).to eq(%w[false none false false])
    expect(publishing(release_plan(rspec: true, minitest: true, tag: "b" * 40).first))
      .to eq(%w[false none false false])
  end
end

RSpec.describe "scripts/release-plan.sh with an existing tag" do
  include ReleaseScriptHelpers

  let(:sha) { "a" * 40 }

  it "keeps the tag and publishes the rest on a re-run after a partial success" do
    expect(publishing(release_plan(rspec: true, minitest: false, tag: sha).first)).to eq(%w[true keep false true])
    expect(publishing(release_plan(rspec: false, minitest: false, tag: sha).first)).to eq(%w[true keep true true])
  end

  it "releases nothing, and warns, when the tag points at another commit" do
    result, err = release_plan(rspec: true, minitest: false, tag: "b" * 40)
    expect(publishing(result)).to eq(%w[false none false false])
    expect(result["blocked"]).to eq("true")
    expect(err).to include("::warning::v1.2.3 points to #{'b' * 40}, not #{sha}")
    expect(err).to include("Re-run the release run of #{'b' * 40}",
                           "If GitHub no longer allows that re-run, run Bump Version with a manual level",
                           "the gem that failed then skips 1.2.3")
  end

  it "is blocked only when the tag is elsewhere and a gem is unpublished" do
    expect(release_plan(rspec: true, minitest: true, tag: "b" * 40).first["blocked"]).to eq("false")
    expect(release_plan(rspec: false, minitest: false, tag: sha).first["blocked"]).to eq("false")
    expect(release_plan(rspec: false, minitest: false).first["blocked"]).to eq("false")
  end

  it "refuses a publication state that is not true or false" do
    result, err = release_plan(rspec: "", minitest: false)
    expect(result).to be_nil
    expect(err).to include("RSPEC_LEAN_PUBLISHED must be true or false")
  end
end
