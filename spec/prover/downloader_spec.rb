# frozen_string_literal: true

require "digest"
require "tmpdir"
require "rspec_lean/prover/downloader"
require "rspec_lean/prover/toolchain"
require_relative "../support/zip_builder"

# Helpers for building fake Lean release archives in Downloader specs.
module DownloaderFixtures
  def build_archive(dir, script: "#!/bin/sh\necho downloaded-lean\nexit 0\n")
    archive = File.join(dir, "lean.zip")
    ZipBuilder.write(archive, [{ name: "lean-4.37.1-linux/bin/lean", data: script, method: 8, mode: 0o100755 }])
    bytes = File.binread(archive)
    [bytes, Digest::SHA256.hexdigest(bytes)]
  end

  def fake_asset(sha256, url: "https://example.test/lean-4.37.1-linux.zip")
    RSpecLean::Prover::Release::Asset.new(
      version: "4.37.1", platform: "linux", filename: "lean-4.37.1-linux.zip",
      url:, sha256:, binary_relative_path: "bin/lean"
    )
  end
end

RSpec.describe RSpecLean::Prover::Downloader, "caching" do
  include DownloaderFixtures

  let(:toolchain) { RSpecLean::Prover::Toolchain::NAME }

  it "downloads, verifies SHA-256, extracts, caches, and reuses on subsequent runs" do
    Dir.mktmpdir do |dir|
      bytes, sha256 = build_archive(dir)
      fetches = 0
      fetcher = lambda do |_url, &chunk|
        fetches += 1
        chunk.call(bytes)
      end
      downloader = described_class.new(toolchain_name: toolchain, cache_dir: File.join(dir, "cache"),
                                       asset: fake_asset(sha256), http_fetcher: fetcher)
      binary = downloader.install!
      expect([fetches, File.executable?(binary), downloader.cached_binary]).to eq([1, true, binary])
      expect(downloader.install!).to eq(binary)
      expect(fetches).to eq(1)
    end
  end
end

RSpec.describe RSpecLean::Prover::Downloader, "marker integrity" do
  include DownloaderFixtures

  let(:toolchain) { RSpecLean::Prover::Toolchain::NAME }

  it "ignores an unverified cache directory whose marker is missing or mismatched" do
    Dir.mktmpdir do |dir|
      bytes, sha256 = build_archive(dir)
      downloader = described_class.new(toolchain_name: toolchain, cache_dir: File.join(dir, "cache"),
                                       asset: fake_asset(sha256), http_fetcher: ->(_url, &c) { c.call(bytes) })
      bin = File.join(downloader.toolchain_dir, "bin/lean")
      FileUtils.mkdir_p(File.dirname(bin))
      File.write(bin, "#!/bin/sh\necho tampered\n", perm: 0o700)
      expect(downloader.cached_binary).to be_nil

      File.write(File.join(downloader.toolchain_dir, described_class::MARKER_FILE), "#{'f' * 64}\n")
      expect(downloader.cached_binary).to be_nil
    end
  end
end

RSpec.describe RSpecLean::Prover::Downloader, "verification" do
  include DownloaderFixtures

  let(:toolchain) { RSpecLean::Prover::Toolchain::NAME }

  it "rejects an archive whose SHA-256 does not match and leaves nothing in the cache" do
    Dir.mktmpdir do |dir|
      bytes, = build_archive(dir)
      downloader = described_class.new(toolchain_name: toolchain, cache_dir: File.join(dir, "cache"),
                                       asset: fake_asset("0" * 64), http_fetcher: ->(_url, &c) { c.call(bytes) })
      expect { downloader.install! }.to raise_error(described_class::Error, /SHA-256 mismatch/)
      expect(downloader.cached_binary).to be_nil
      expect(File).not_to exist(downloader.toolchain_dir)
    end
  end

  it "reports an archive that cannot be extracted as a download error and caches nothing" do
    Dir.mktmpdir do |dir|
      archive = File.join(dir, "bad.zip")
      ZipBuilder.write(archive, [{ name: "root/../../evil", data: "x", method: 0, mode: 0o100644 }])
      bytes = File.binread(archive)
      downloader = described_class.new(toolchain_name: toolchain, cache_dir: File.join(dir, "cache"),
                                       asset: fake_asset(Digest::SHA256.hexdigest(bytes)),
                                       http_fetcher: ->(_url, &c) { c.call(bytes) })
      expect { downloader.install! }.to raise_error(described_class::Error, /Failed to extract/)
      expect(File).not_to exist(downloader.toolchain_dir)
    end
  end

  it "refuses non-HTTPS download URLs" do
    Dir.mktmpdir do |dir|
      asset = fake_asset("a" * 64, url: "http://example.test/lean.zip")
      downloader = described_class.new(toolchain_name: toolchain, cache_dir: File.join(dir, "cache"), asset:)
      expect { downloader.install! }.to raise_error(described_class::Error, /non-HTTPS/)
    end
  end
end

RSpec.describe RSpecLean::Prover::Downloader, ".default_cache_dir" do
  it "reports a missing home directory as a download error" do
    allow(Dir).to receive(:home).and_raise(ArgumentError, "couldn't find login name")
    expect { described_class.default_cache_dir(env: {}, host_os: "linux") }
      .to raise_error(described_class::Error, /RSPEC_LEAN_CACHE_DIR/)
  end

  it "resolves cache paths across platforms and environment overrides" do
    expect(described_class.default_cache_dir(env: { "RSPEC_LEAN_CACHE_DIR" => "/custom/cache" }))
      .to eq(File.expand_path("/custom/cache"))
    expect(described_class.default_cache_dir(env: { "XDG_CACHE_HOME" => "/xdg" }, host_os: "linux", home: "/home/u"))
      .to eq("/xdg/rspec-lean")
    expect(described_class.default_cache_dir(env: {}, host_os: "linux", home: "/home/u"))
      .to eq("/home/u/.cache/rspec-lean")
    expect(described_class.default_cache_dir(env: {}, host_os: "darwin24", home: "/Users/u"))
      .to eq("/Users/u/Library/Caches/rspec-lean")
    expect(described_class.default_cache_dir(env: { "LOCALAPPDATA" => "C:/Users/u/AppData/Local" },
                                             host_os: "mingw32", home: "C:/Users/u"))
      .to eq("C:/Users/u/AppData/Local/rspec-lean")
  end
end
