# frozen_string_literal: true

require_relative "../scripts/release_published"

RSpec.describe "GitHub release publication" do
  let(:tag) { "v1.2.3" }
  let(:draft) { { "tag_name" => tag, "draft" => true } }

  it "allows publication when the draft guessed the actual tag" do
    expect(release_published?([[draft]], tag)).to be(false)
  end

  it "ignores the other gem and previous versions" do
    releases = ["minitest-lean-v1.2.3", "v1.2.2"].map { |name| { "tag_name" => name, "draft" => false } }
    expect(release_published?([releases], tag)).to be(false)
  end

  it "detects an already published release on a later page" do
    expect(release_published?([[draft], [draft.merge("draft" => false)]], tag)).to be(true)
  end

  it "rejects incomplete publication data" do
    expect { release_published?([[{ "tag_name" => tag }]], tag) }.to raise_error(KeyError)
  end
end

RSpec.describe "First release comparison" do
  let(:refs) do
    <<~REFS
      a refs/tags/v0.0.9
      b refs/tags/v0.0.10
      c refs/tags/v0.0.11
      d refs/tags/v0.0.11^{}
      e refs/tags/minitest-lean-v1.0.0
    REFS
  end

  it "uses the previous numeric tag for a draft at an annotated tag" do
    pages = [[{ "draft" => true, "tag_name" => "v0.0.11" }, { "draft" => false, "tag_name" => "minitest-lean-v1" }]]
    expect(first_baseline(pages, refs, "d", nil)).to eq("v0.0.10")
  end

  it "excludes later tags on reruns" do
    expect(first_baseline([], refs, "b", "v0.0.10")).to eq("v0.0.9")
  end

  it "leaves comparison to Release Drafter once a release exists" do
    expect(first_baseline([[], [{ "draft" => false, "tag_name" => "v0.0.9" }]], refs, "d", nil)).to be_nil
  end

  it "allows a repository without previous tags" do
    expect(first_baseline([], "", "a", nil)).to be_nil
  end
end
