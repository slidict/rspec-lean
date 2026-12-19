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
    release = { "draft" => false, "prerelease" => false, "tag_name" => "v0.0.9" }
    expect(first_baseline([[], [release]], refs, "d", nil)).to be_nil
  end

  it "allows a repository without previous tags" do
    expect(first_baseline([], "", "a", nil)).to be_nil
  end
end

RSpec.describe "Prerelease history" do
  let(:refs) { "a refs/tags/v0.0.9\nb refs/tags/v0.0.10\n" }

  it "does not count a published prerelease as a release" do
    pages = [[{ "draft" => false, "prerelease" => true, "tag_name" => "v0.0.9" }]]
    expect(rspec_release?(pages)).to be(false)
    expect(first_baseline(pages, refs, "c", nil)).to eq("v0.0.10")
  end

  it "counts a published full release" do
    expect(rspec_release?([[{ "draft" => false, "prerelease" => false, "tag_name" => "v0.0.9" }]])).to be(true)
  end
end

RSpec.describe "Publishing notes for a tag" do
  let(:refs) do
    <<~REFS
      a refs/tags/v0.0.9
      b refs/tags/v0.0.10
      c refs/tags/v0.0.11
      d refs/tags/v0.0.11^{}
      e refs/tags/v0.1.0
      f refs/tags/minitest-lean-v9.0.0
    REFS
  end

  it "compares with the largest tag below the released one, even when later releases exist" do
    expect(previous_tag(refs, "v0.0.11")).to eq("v0.0.10")
    expect(previous_tag(refs, "v0.1.0")).to eq("v0.0.11")
  end

  it "has no baseline for the first tag" do
    expect(previous_tag(refs, "v0.0.9")).to be_nil
  end

  it "marks only the newest tag as latest" do
    expect(latest_tag?(refs, "v0.1.0")).to be(true)
    expect(latest_tag?(refs, "v0.0.11")).to be(false)
  end
end

RSpec.describe "Notes baseline after a half-published version" do
  let(:refs) do
    <<~REFS
      a refs/tags/v0.0.9
      b refs/tags/v0.0.10
      c refs/tags/v0.0.11
      e refs/tags/v0.1.0
    REFS
  end

  it "skips a tag that never got a published release, such as a half-published version" do
    released = ->(*names) { [names.map { |name| { "tag_name" => name, "draft" => false } }] }
    expect(previous_tag(refs, "v0.0.11", released.call("v0.0.9"))).to eq("v0.0.9")
    expect(previous_tag(refs, "v0.1.0", released.call("v0.0.9", "v0.0.10"))).to eq("v0.0.10")
  end

  it "ignores drafts and falls back to the previous tag when no lower tag has a release" do
    drafts = [[{ "tag_name" => "v0.0.10", "draft" => true }, { "tag_name" => "v0.1.0", "draft" => false }]]
    expect(previous_tag(refs, "v0.0.11", drafts)).to eq("v0.0.10")
  end
end

RSpec.describe "Release in progress" do
  let(:refs) { "a refs/tags/v0.0.9\nb refs/tags/v0.0.10\n" }

  def release(tag, draft: false, prerelease: false)
    { "tag_name" => tag, "draft" => draft, "prerelease" => prerelease }
  end

  it "is in progress when a tag is newer than every published release" do
    expect(release_in_progress?([[release("v0.0.9")]], refs)).to be(true)
  end

  it "is not in progress once the newest tag is published" do
    expect(release_in_progress?([[release("v0.0.9"), release("v0.0.10")]], refs)).to be(false)
  end

  it "ignores drafts and prereleases of the newest tag" do
    pages = [[release("v0.0.9"), release("v0.0.10", draft: true), release("v0.0.10", prerelease: true)]]
    expect(release_in_progress?(pages, refs)).to be(true)
  end

  it "leaves tags from before the first GitHub Release alone" do
    expect(release_in_progress?([[release("v0.0.10", draft: true)]], refs)).to be(false)
  end
end

RSpec.describe "Release baseline command" do
  require "json"
  require "open3"
  require "rbconfig"
  require "tmpdir"

  let(:script) { File.expand_path("../scripts/release_published.rb", __dir__) }
  let(:pages) { [[{ "tag_name" => "v0.1.0", "draft" => false, "prerelease" => false }]] }

  def baseline(env)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "tags"), "a refs/tags/v0.0.10\nb refs/tags/v0.0.11\nc refs/tags/v0.1.0\n")
      output, status = Open3.capture2(env, RbConfig.ruby, script, "--baseline", File.join(dir, "tags"),
                                      stdin_data: JSON.generate(pages))
      expect(status).to be_success
      output.lines(chomp: true)
    end
  end

  it "gives publish-notes the previous tag and keeps an older version from becoming Latest" do
    expect(baseline("TAG" => "v0.0.11", "GITHUB_SHA" => "b")).to eq(%w[published=false from=v0.0.10 latest=false])
  end

  it "keeps the draft baseline and reports whether a release is in progress" do
    expect(baseline("GITHUB_SHA" => "d")).to eq(%w[in_progress=false from=])
  end
end
