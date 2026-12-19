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
