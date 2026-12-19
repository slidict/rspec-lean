# frozen_string_literal: true

require "digest"
require_relative "../support/release_scripts"

# scripts/push-gem.sh with a fake gem command and a fake RubyGems.org, run in a
# directory that holds the "built" gem.
RSpec.shared_context "with a fake gem command" do
  let(:dir) { Dir.mktmpdir }
  let(:built) { Digest::SHA256.hexdigest("the built gem") }
  let(:other) { Digest::SHA256.hexdigest("another build") }
  let(:listed) { { status: 200, body: ReleaseScripts.versions_with_sha("1.2.3" => built) } }
  let(:different) { { status: 200, body: ReleaseScripts.versions_with_sha("1.2.3" => other) } }
  let(:unlisted) { { status: 200, body: ReleaseScripts.versions_with_sha("1.2.2" => other) } }
  let(:without_sha) { { status: 200, body: ReleaseScripts.versions("1.2.3") } }

  before { File.write(File.join(dir, "rspec-lean-1.2.3.gem"), "the built gem") }

  after { FileUtils.remove_entry(dir) }

  def push(gem_status:, answers:)
    ReleaseScripts.fake_rubygems(dir, "rspec-lean" => answers)
    ReleaseScripts.fake_command(dir, "gem", ReleaseScripts::FAKE_GEM)
    File.write(File.join(dir, "gem.status"), gem_status.to_s)
    ReleaseScripts.run("push-gem.sh", "rspec-lean", "1.2.3", path: dir, chdir: dir)
  end
end

RSpec.describe "scripts/push-gem.sh" do
  include_context "with a fake gem command"

  it "pushes the built gem once and asks nothing of RubyGems.org when the push works" do
    expect(push(gem_status: 0, answers: unlisted).last).to be_success
    expect(ReleaseScripts.calls(dir, "gem")).to eq(["push rspec-lean-1.2.3.gem\n"])
    expect(File.exist?(File.join(dir, "rspec-lean.count"))).to be(false)
  end

  it "treats a failed push as done when the listed checksum is the built gem's" do
    out, _, status = push(gem_status: 1, answers: [unlisted, listed])
    expect(status).to be_success
    expect(out).to include("rspec-lean 1.2.3 is already on RubyGems.org with the same checksum")
  end

  it "fails at once when the listed version has another checksum" do
    _, err, status = push(gem_status: 1, answers: different)
    expect(status).not_to be_success
    expect(err).to include("different checksum", other, built)
  end

  it "fails when the version is still not listed after the failed push" do
    _, err, status = push(gem_status: 1, answers: unlisted)
    expect(status).not_to be_success
    expect(err).to include("::error::Could not push rspec-lean 1.2.3")
  end

  it "rejects missing arguments" do
    expect(ReleaseScripts.run("push-gem.sh", "rspec-lean").last.exitstatus).to eq(2)
  end
end

RSpec.describe "scripts/push-gem.sh failures and error output" do
  include_context "with a fake gem command"

  it "fails when RubyGems.org reports no checksum for the version" do
    _, err, status = push(gem_status: 1, answers: without_sha)
    expect(status).not_to be_success
    expect(err).to include("reports no SHA-256", "::error::Could not push rspec-lean 1.2.3")
  end

  it "leaves no error annotation from an earlier listing attempt when a later one succeeds" do
    out, err, status = push(gem_status: 1, answers: [{ status: 503 }, listed])
    expect(status).to be_success
    expect([out, err].join).not_to include("::error::")
  end

  it "reports the last listing error when every attempt fails" do
    _, err, status = push(gem_status: 1, answers: { status: 500 })
    expect(status).not_to be_success
    expect(err).to include("HTTP 500", "::error::Could not push rspec-lean 1.2.3")
  end

  it "fails when the built gem file is missing" do
    FileUtils.rm(File.join(dir, "rspec-lean-1.2.3.gem"))
    _, err, status = push(gem_status: 1, answers: listed)
    expect(status).not_to be_success
    expect(err).to include("rspec-lean-1.2.3.gem does not exist")
  end
end
