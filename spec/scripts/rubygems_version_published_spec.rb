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
    out, err, status = published_check({ status: 404, body: "This rubygem could not be found." }, gem: "minitest-lean")
    expect([out, err, status.success?]).to eq(["false\n", "", true])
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

# Runs the script against a fake whose answers come in order. Returns its
# output, error output, status and how many requests it made.
module RetryHelpers
  def check_with(answers, env: {})
    Dir.mktmpdir do |dir|
      ReleaseScripts.fake_rubygems(dir, "rspec-lean" => answers)
      out, err, status = ReleaseScripts.run("rubygems-version-published.sh", "rspec-lean", "1.2.3", path: dir, env:)
      [out, err, status, File.read(File.join(dir, "rspec-lean.count")).to_i]
    end
  end
end

RSpec.describe "scripts/rubygems-version-published.sh retries" do
  include RetryHelpers

  let(:listed) { { status: 200, body: ReleaseScripts.versions("1.2.3") } }

  it "retries a server error and a failed request, then reads the answer" do
    out, _, status, requests = check_with([{ status: 503 }, { failed: true }, listed])
    expect([out, status.success?, requests]).to eq(["true\n", true, 3])
  end

  it "retries rate limiting" do
    out, _, status, requests = check_with([{ status: 429 }, { status: 200, body: ReleaseScripts.versions("1.2.2") }])
    expect([out, status.success?, requests]).to eq(["false\n", true, 2])
  end

  it "gives up after three requests and never reports unpublished" do
    out, err, status, requests = check_with({ status: 500 })
    expect([out, status.success?, requests]).to eq(["", false, 3])
    expect(err).to include("HTTP 500")
  end

  it "does not retry a clean 404 or a malformed answer" do
    expect(check_with({ status: 404 }).values_at(0, 3)).to eq(["false\n", 1])
    expect(check_with({ status: 200, body: "<html>" }).last).to eq(1)
  end

  it "makes as many requests as RUBYGEMS_ATTEMPTS says" do
    expect(check_with({ failed: true }, env: { "RUBYGEMS_ATTEMPTS" => "5" }).last).to eq(5)
  end
end

module ShaCheck
  def sha_check(answer)
    Dir.mktmpdir do |dir|
      ReleaseScripts.fake_rubygems(dir, "rspec-lean" => answer)
      ReleaseScripts.run("rubygems-version-published.sh", "rspec-lean", "1.2.3", "--sha", path: dir)
    end
  end
end

RSpec.describe "scripts/rubygems-version-published.sh --sha" do
  include ReleaseScriptHelpers
  include ShaCheck

  let(:sha) { "a" * 64 }

  it "prints the checksum RubyGems.org reports for the version" do
    body = ReleaseScripts.versions_with_sha("1.2.2" => "b" * 64, "1.2.3" => sha)
    out, _, status = sha_check({ status: 200, body: })
    expect([out, status.success?]).to eq(["#{sha}\n", true])
  end

  it "prints false when the version is not listed, or the gem was never published" do
    expect(sha_check({ status: 200, body: ReleaseScripts.versions_with_sha("1.2.2" => sha) }).first).to eq("false\n")
    expect(sha_check({ status: 404 }).first).to eq("false\n")
  end
end

RSpec.describe "scripts/rubygems-version-published.sh --sha entries" do
  include ReleaseScriptHelpers
  include ShaCheck

  let(:sha) { "a" * 64 }

  it "reads the ruby-platform entry among platform gems" do
    body = [{ "number" => "1.2.3", "platform" => "java", "sha" => "c" * 64 },
            { "number" => "1.2.3", "platform" => "ruby", "sha" => sha }].to_json
    expect(sha_check({ status: 200, body: }).first).to eq("#{sha}\n")
  end

  it "fails rather than assume when the entry has no usable checksum" do
    [ReleaseScripts.versions("1.2.3"), [{ "number" => "1.2.3", "sha" => "short" }].to_json].each do |body|
      out, err, status = sha_check({ status: 200, body: })
      expect([out, status.success?]).to eq(["", false])
      expect(err).to include("reports no SHA-256")
    end
  end
end

RSpec.describe "scripts/rubygems-version-published.sh with a broken curl" do
  include RetryHelpers

  it "fails at once and says curl failed, without retrying" do
    _, err, status, requests = check_with({ failed: 127 })
    expect([status.success?, requests]).to eq([false, 1])
    expect(err).to include("curl failed with exit code 127")
    expect(err).not_to include("Could not reach")
  end

  it "still retries a network failure of curl" do
    _, err, _, requests = check_with({ failed: 28 })
    expect(requests).to eq(3)
    expect(err).to include("Could not reach RubyGems.org")
  end

  it "reports other client errors as unreadable without retrying" do
    out, err, status, requests = check_with({ status: 403 })
    expect([out, status.success?, requests]).to eq(["", false, 1])
    expect(err).to include("HTTP 403")
  end
end
