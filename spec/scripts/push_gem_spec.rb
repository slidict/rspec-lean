# frozen_string_literal: true

require_relative "../support/release_scripts"

# scripts/push-gem.sh with a fake gem command and a fake RubyGems.org.
RSpec.shared_context "with a fake gem command" do
  let(:dir) { Dir.mktmpdir }
  let(:listed) { { status: 200, body: ReleaseScripts.versions("1.2.3") } }
  let(:unlisted) { { status: 200, body: ReleaseScripts.versions("1.2.2") } }

  after { FileUtils.remove_entry(dir) }

  def push(gem_status:, answers:)
    ReleaseScripts.fake_rubygems(dir, "rspec-lean" => answers)
    ReleaseScripts.fake_command(dir, "gem", ReleaseScripts::FAKE_GEM)
    File.write(File.join(dir, "gem.status"), gem_status.to_s)
    ReleaseScripts.run("push-gem.sh", "rspec-lean", "1.2.3", path: dir)
  end
end

RSpec.describe "scripts/push-gem.sh" do
  include_context "with a fake gem command"

  it "pushes the built gem once and asks nothing of RubyGems.org when the push works" do
    expect(push(gem_status: 0, answers: unlisted).last).to be_success
    expect(ReleaseScripts.calls(dir, "gem")).to eq(["push rspec-lean-1.2.3.gem\n"])
    expect(File.exist?(File.join(dir, "rspec-lean.count"))).to be(false)
  end

  it "treats a failed push as done when the version is listed afterwards" do
    out, _, status = push(gem_status: 1, answers: [unlisted, listed])
    expect(status).to be_success
    expect(out).to include("rspec-lean 1.2.3 is already on RubyGems.org")
  end

  it "fails when the version is still not listed after the failed push" do
    _, err, status = push(gem_status: 1, answers: unlisted)
    expect(status).not_to be_success
    expect(err).to include("::error::Could not push rspec-lean 1.2.3")
  end

  it "fails when the listing cannot be read after the failed push" do
    expect(push(gem_status: 1, answers: { status: 500 }).last).not_to be_success
  end

  it "rejects missing arguments" do
    _, _, status = ReleaseScripts.run("push-gem.sh", "rspec-lean")
    expect(status.exitstatus).to eq(2)
  end
end
