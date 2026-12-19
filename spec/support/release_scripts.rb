# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "shellwords"
require "tmpdir"

# Runs the release scripts against a fake curl on PATH, so no request leaves
# the machine. The fake answers each gem from files in its directory:
# <gem>.status (HTTP code), <gem>.json (body) and <gem>.fail (curl itself fails).
# For the nth request of a gem, <gem>.<n>.status, .json and .fail win if present,
# so an answer can change between retries.
module ReleaseScripts
  ROOT = File.expand_path("../..", __dir__)

  FAKE_CURL = <<~SH
    #!/bin/sh
    out=""
    url=""
    fail_http=false
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --output) out=$2; shift ;;
        --write-out | --connect-timeout | --max-time) shift ;;
        --fail) fail_http=true ;;
        https://*) url=$1 ;;
      esac
      shift
    done
    gem=$(basename "$url" .json)
    dir=$(dirname "$0")
    n=$(( $(cat "$dir/$gem.count" 2>/dev/null || echo 0) + 1 ))
    echo "$n" > "$dir/$gem.count"
    key=$gem
    for ext in fail status; do
      [ -e "$dir/$gem.$n.$ext" ] && key=$gem.$n
    done
    if [ -e "$dir/$key.fail" ]; then
      code=$(cat "$dir/$key.fail")
      echo "curl: (${code:-6}) failed" >&2
      exit "${code:-6}"
    fi
    cat "$dir/$key.json" > "$out" 2>/dev/null || : > "$out"
    status=$(cat "$dir/$key.status")
    printf '%s' "$status"
    if [ "$fail_http" = true ] && [ "$status" -ge 400 ]; then
      echo "curl: (22) HTTP $status" >&2
      exit 22
    fi
  SH

  GIT_BIN = ENV.fetch("PATH").split(File::PATH_SEPARATOR).map { |dir| File.join(dir, "git") }
               .find { |path| File.file?(path) && File.executable?(path) } ||
            raise("The release script specs need a git executable on PATH")

  # Lists the refs of git ls-remote in reverse order, so a peeled tag line comes
  # first. A failing ls-remote fails the whole command.
  FAKE_GIT = <<~SH.freeze
    #!/usr/bin/env bash
    set -o pipefail
    if [ "$1" = ls-remote ]; then
      #{Shellwords.escape(GIT_BIN)} "$@" | awk '{ line[NR] = $0 } END { for (i = NR; i > 0; i--) print line[i] }'
    else
      exec #{Shellwords.escape(GIT_BIN)} "$@"
    fi
  SH

  # A gem command that fails or succeeds as <dir>/gem.status says, recording its arguments.
  FAKE_GEM = <<~SH
    #!/bin/sh
    echo "$@" >> "$(dirname "$0")/gem.calls"
    exit "$(cat "$(dirname "$0")/gem.status")"
  SH

  # The environment that keeps a throwaway repository independent of the developer's git setup.
  GIT_ENV = { "GIT_CONFIG_GLOBAL" => File::NULL, "GIT_CONFIG_SYSTEM" => File::NULL,
              "GIT_CONFIG_NOSYSTEM" => "1" }.freeze
  GIT_FLAGS = %w[-c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c tag.gpgsign=false
                 -c core.hooksPath=/dev/null].freeze

  module_function

  # Answers for one gem: a status and a body, or failed: true (curl exit 6) or
  # failed: <exit code>. A list answers
  # the first request with its first element, and so on; the last one repeats.
  def fake_rubygems(dir, answers)
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, "curl"), FAKE_CURL, perm: 0o700)
    answers.each do |gem, answer|
      list = [answer].flatten(1)
      list.each_with_index { |item, index| write_answer(dir, "#{gem}.#{index + 1}", item) } if list.size > 1
      write_answer(dir, gem, list.last)
    end
    dir
  end

  def write_answer(dir, key, answer)
    if answer[:failed]
      code = answer[:failed] == true ? "" : answer[:failed].to_s
      return File.write(File.join(dir, "#{key}.fail"), code)
    end

    File.write(File.join(dir, "#{key}.status"), answer.fetch(:status).to_s)
    File.write(File.join(dir, "#{key}.json"), answer.fetch(:body, ""))
  end

  def fake_command(dir, name, body)
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, name), body, perm: 0o700)
  end

  def calls(dir, name)
    file = File.join(dir, "#{name}.calls")
    File.exist?(file) ? File.readlines(file) : []
  end

  def outputs(text) = text.lines.to_h { |line| line.chomp.split("=", 2) }

  def versions(*numbers) = numbers.map { |number| { "number" => number } }.to_json

  # A versions answer where each version carries the SHA-256 RubyGems.org reports.
  def versions_with_sha(shas)
    shas.map { |number, sha| { "number" => number, "platform" => "ruby", "sha" => sha } }.to_json
  end

  def run(script, *, env: {}, path: nil, chdir: ROOT)
    search_path = [path, ENV.fetch("PATH")].compact.join(File::PATH_SEPARATOR)
    environment = { "RUBYGEMS_RETRY_DELAY" => "0" }.merge(env).merge("PATH" => search_path)
    Open3.capture3(environment, "bash", File.join(ROOT, "scripts", script), *, chdir:)
  end

  def git(dir, *args)
    out, err, status = Open3.capture3(GIT_ENV, "git", *GIT_FLAGS, *args, chdir: dir)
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
  # With reversed_listing: true, git ls-remote lists its refs in reverse order.
  def check(rspec: false, minitest: false, answers: nil, reversed_listing: false, **options)
    published = ->(yes) { { status: 200, body: ReleaseScripts.versions(*(yes ? ["1.2.3"] : [])) } }
    answers ||= { "rspec-lean" => published.call(rspec), "minitest-lean" => published.call(minitest) }
    ReleaseScripts.fake_rubygems(fake, answers)
    ReleaseScripts.fake_command(fake, "git", ReleaseScripts::FAKE_GIT) if reversed_listing
    args = options.fetch(:args, [])
    ReleaseScripts.run("release-check.sh", head, *args, path: fake, chdir: work, env: options.fetch(:env, {}))
  end
end
