# frozen_string_literal: true

require "json"
require_relative "../support/release_scripts"

RSpec.describe "scripts/rubygems-version-published.sh with a valid answer" do
  include ReleaseScriptHelpers

  it "prints true when RubyGems.org lists the version" do
    out, _, status = published_check({ status: 200, body: ReleaseScripts.versions("1.2.2", "1.2.3") })
    expect([out, status.success?]).to eq(["true\n", true])
  end

  it "prints false when the gem exists without the version" do
    out, _, status = published_check({ status: 200, body: ReleaseScripts.versions("1.2.2") })
    expect([out, status.success?]).to eq(["false\n", true])
  end

  it "prints false for a gem that was never published" do
    out, _, status = published_check({ status: 404, body: "This rubygem could not be found." }, gem: "minitest-lean")
    expect([out, status.success?]).to eq(["false\n", true])
  end
end

RSpec.describe "scripts/rubygems-version-published.sh with a failure" do
  include ReleaseScriptHelpers

  {
    "a server error" => { status: 500, body: "oops" },
    "rate limiting" => { status: 429, body: "" },
    "a malformed body" => { status: 200, body: "<html>maintenance</html>" },
    "a body that is not a version list" => { status: 200, body: { "error" => "x" }.to_json },
    "entries without a version number" => { status: 200, body: [{ "name" => "rspec-lean" }].to_json },
    "a failed request" => { failed: true }
  }.each do |label, answer|
    it "fails on #{label} and never reports unpublished" do
      out, err, status = published_check(answer)
      expect(status).not_to be_success
      expect(out).to be_empty
      expect(err).to include("::error::")
    end
  end

  it "rejects missing, malformed or extra arguments" do
    [[], ["rspec-lean"], ["rspec-lean", "1.2"], ["Bad/Name", "1.2.3"], %w[rspec-lean 1.2.3 extra]].each do |args|
      _, _, status = ReleaseScripts.run("rubygems-version-published.sh", *args, path: "/nonexistent")
      expect(status).not_to be_success, args.inspect
    end
  end
end
