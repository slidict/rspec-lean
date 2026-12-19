# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# Runs the release scripts against a fake curl on PATH, so no request leaves
# the machine. The fake answers each gem from files in its directory:
# <gem>.status (HTTP code), <gem>.json (body) and <gem>.fail (curl itself fails).
module ReleaseScripts
  ROOT = File.expand_path("../..", __dir__)

  FAKE_CURL = <<~SH
    #!/bin/sh
    out=""
    url=""
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --output) out=$2; shift ;;
        --write-out | --max-time) shift ;;
        https://*) url=$1 ;;
      esac
      shift
    done
    gem=$(basename "$url" .json)
    dir=$(dirname "$0")
    if [ -e "$dir/$gem.fail" ]; then
      echo "curl: (6) Could not resolve host" >&2
      exit 6
    fi
    cat "$dir/$gem.json" > "$out" 2>/dev/null || : > "$out"
    cat "$dir/$gem.status"
  SH

  module_function

  # Answers for one gem: a status and a body, or failed: true.
  def fake_rubygems(dir, answers)
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, "curl"), FAKE_CURL, perm: 0o700)
    answers.each do |gem, answer|
      next File.write(File.join(dir, "#{gem}.fail"), "") if answer[:failed]

      File.write(File.join(dir, "#{gem}.status"), answer.fetch(:status).to_s)
      File.write(File.join(dir, "#{gem}.json"), answer.fetch(:body, ""))
    end
    dir
  end

  def outputs(text) = text.lines.to_h { |line| line.chomp.split("=", 2) }

  def versions(*numbers) = numbers.map { |number| { "number" => number } }.to_json

  def run(script, *, env: {}, path: nil, chdir: ROOT)
    environment = env.merge("PATH" => [path, ENV.fetch("PATH")].compact.join(File::PATH_SEPARATOR))
    Open3.capture3(environment, "bash", File.join(ROOT, "scripts", script), *, chdir:)
  end

  def git(dir, *args)
    out, err, status = Open3.capture3("git", "-c", "user.name=t", "-c", "user.email=t@example.com", *args, chdir: dir)
    raise "git #{args.join(' ')}: #{err}" unless status.success?

    out.strip
  end
end

# Helpers shared by the release script specs.
module ReleaseScriptHelpers
  def published_check(answer, gem: "rspec-lean", version: "1.2.3")
    Dir.mktmpdir do |dir|
      ReleaseScripts.fake_rubygems(dir, gem => answer)
      ReleaseScripts.run("rubygems-version-published.sh", gem, version, path: dir)
    end
  end

  def release_plan(rspec:, minitest:, tag: nil, sha: "a" * 40)
    env = { "RELEASE_SHA" => sha, "VERSION" => "1.2.3", "TAG_COMMIT" => tag.to_s,
            "RSPEC_LEAN_PUBLISHED" => rspec.to_s, "MINITEST_LEAN_PUBLISHED" => minitest.to_s }
    out, err, status = ReleaseScripts.run("release-plan.sh", env:)
    [status.success? ? ReleaseScripts.outputs(out) : nil, err]
  end

  def publishing(result) = result.values_at("needed", "tag_action", "publish_rspec_lean", "publish_minitest_lean")

  # Each local gem's lockfile entries, with or without a trailing \r (a CRLF checkout).
  def lockfile_entries(lock) = lock.scan(/^ +(rspec-lean|minitest-lean) \(([^)]+)\)\r?$/).uniq

  # A copy of the files the bump changes, plus the adapters that read the version.
  def stage_bump(dir)
    %w[lib/rspec_lean/version.rb lib/rspec/lean/version.rb lib/minitest/lean/version.rb Gemfile.lock].each do |file|
      FileUtils.mkdir_p(File.dirname(File.join(dir, file)))
      FileUtils.cp(File.join(ReleaseScripts::ROOT, file), File.join(dir, file))
    end
  end

  # The VERSION an adapter's version file gives in a fresh process.
  def adapter_version(dir, adapter)
    constant = adapter == "rspec" ? "RSpec" : "Minitest"
    script = "load ARGV[0]; puts #{constant}::Lean::VERSION"
    Open3.capture2(RbConfig.ruby, "-e", script, File.join(dir, "lib/#{adapter}/lean/version.rb")).first.strip
  end
end

# A throwaway clone whose origin is a local bare repository, holding only the
# version source, so release-check.sh reads real tags without any network.
class ReleaseRepository
  attr_reader :work, :fake

  def initialize(dir)
    @origin = File.join(dir, "origin.git")
    @work = File.join(dir, "work")
    @fake = File.join(dir, "fake")
    ReleaseScripts.git(dir, "init", "-q", "--bare", @origin)
    write_version
    [%w[init -q], %w[add .], %w[commit -q -m release], ["remote", "add", "origin", @origin]].each do |args|
      ReleaseScripts.git(work, *args)
    end
  end

  def write_version
    FileUtils.mkdir_p(File.join(work, "lib/rspec_lean"))
    File.write(File.join(work, "lib/rspec_lean/version.rb"), %(module RSpecLean\n  VERSION = "1.2.3"\nend\n))
  end

  def head = ReleaseScripts.git(work, "rev-parse", "HEAD")

  def commit_later = ReleaseScripts.git(work, "commit", "-q", "--allow-empty", "-m", "later")

  def push_tag(*options)
    ReleaseScripts.git(work, "tag", *options, "v1.2.3")
    ReleaseScripts.git(work, "push", "-q", @origin, "refs/tags/v1.2.3")
  end

  # Answers the fake RubyGems.org with each gem published or not, or with raw answers.
  def check(rspec: false, minitest: false, answers: nil)
    published = ->(yes) { { status: 200, body: ReleaseScripts.versions(*(yes ? ["1.2.3"] : [])) } }
    answers ||= { "rspec-lean" => published.call(rspec), "minitest-lean" => published.call(minitest) }
    ReleaseScripts.fake_rubygems(fake, answers)
    ReleaseScripts.run("release-check.sh", head, path: fake, chdir: work)
  end
end
