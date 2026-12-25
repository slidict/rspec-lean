# frozen_string_literal: true

require "digest"
require "tmpdir"
require "rspec_lean/prover/downloader"
require "rspec_lean/prover/toolchain"
require_relative "../support/zip_builder"

# Helpers for building fake Lean release archives in Downloader specs.
module DownloaderFixtures
  LIBRARY = "lib/lean/libleanshared.so"
  PRELUDE = "lib/lean/Init/Prelude.olean"

  # Returns the archive bytes, its SHA-256 and the digest of its runtime records.
  def build_archive(dir, script: "#!/bin/sh\necho downloaded-lean\nexit 0\n")
    archive = File.join(dir, "lean.zip")
    ZipBuilder.write(archive, [
                       { name: "lean-4.37.1-linux/bin/lean", data: script, method: 8, mode: 0o100755 },
                       { name: "lean-4.37.1-linux/#{LIBRARY}", data: "library", method: 8, mode: 0o100644 },
                       { name: "lean-4.37.1-linux/#{PRELUDE}", data: "prelude", method: 8, mode: 0o100644 },
                       { name: "lean-4.37.1-linux/lib/lean/libLean.a", data: "static", method: 8, mode: 0o100644 }
                     ])
    bytes = File.binread(archive)
    [bytes, Digest::SHA256.hexdigest(bytes), runtime_digest(archive, dir)]
  end

  def runtime_digest(archive, dir)
    tree = Dir.mktmpdir("runtime-", dir)
    RSpecLean::Prover::ZipExtractor.extract(archive, tree, strip_components: 1)
    RSpecLean::Prover::RuntimeManifest.digest(RSpecLean::Prover::RuntimeManifest.build(tree, "bin/lean"))
  end

  def fake_asset(sha256, runtime_sha256 = "0" * 64, url: "https://example.test/lean-4.37.1-linux.zip")
    RSpecLean::Prover::Release::Asset.new(
      version: "4.37.1", platform: "linux", filename: "lean-4.37.1-linux.zip",
      url:, sha256:, binary_relative_path: "bin/lean", runtime_sha256:
    )
  end

  def installed(dir, **options)
    bytes, sha256, runtime = build_archive(dir)
    downloader = RSpecLean::Prover::Downloader.new(
      toolchain_name: RSpecLean::Prover::Toolchain::NAME, cache_dir: File.join(dir, "cache"),
      asset: fake_asset(sha256, runtime), http_fetcher: ->(_url, &c) { c.call(bytes) }, **options
    )
    [downloader, downloader.install!]
  end
end

RSpec.describe RSpecLean::Prover::Downloader, "caching" do
  include DownloaderFixtures

  let(:toolchain) { RSpecLean::Prover::Toolchain::NAME }

  it "downloads, verifies SHA-256, extracts, caches, and reuses on subsequent runs" do
    Dir.mktmpdir do |dir|
      bytes, sha256, runtime = build_archive(dir)
      fetches = 0
      fetcher = lambda do |_url, &chunk|
        fetches += 1
        chunk.call(bytes)
      end
      downloader = described_class.new(toolchain_name: toolchain, cache_dir: File.join(dir, "cache"),
                                       asset: fake_asset(sha256, runtime), http_fetcher: fetcher)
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
      bytes, sha256, runtime = build_archive(dir)
      downloader = described_class.new(toolchain_name: toolchain, cache_dir: File.join(dir, "cache"),
                                       asset: fake_asset(sha256, runtime),
                                       http_fetcher: ->(_url, &c) { c.call(bytes) })
      bin = File.join(downloader.toolchain_dir, "bin/lean")
      FileUtils.mkdir_p(File.dirname(bin))
      File.write(bin, "#!/bin/sh\necho tampered\n", perm: 0o700)
      expect(downloader.cached_binary).to be_nil

      File.write(File.join(downloader.toolchain_dir, described_class::MARKER_FILE), "#{'f' * 64}\n")
      expect(downloader.cached_binary).to be_nil
    end
  end
end

RSpec.describe RSpecLean::Prover::Downloader, "runtime file verification" do
  include DownloaderFixtures

  it "writes per-file records and rejects a cached binary replaced after installation" do
    Dir.mktmpdir do |dir|
      downloader, binary = installed(dir)
      records = File.read(File.join(downloader.toolchain_dir, RSpecLean::Prover::RuntimeManifest::FILE_NAME))
      expect(records.lines.map { |line| line.split.last })
        .to eq(["bin/lean", "lib/lean/Init/Prelude.olean", "lib/lean/libLean.a", "lib/lean/libleanshared.so"])

      File.write(binary, "#!/bin/sh\necho tampered\n")
      expect(downloader.cached_binary).to be_nil
      expect(downloader.rejection).to include("bin/lean differs")
    end
  end

  it "rejects a replaced shared library, a replaced prelude module and a library planted under a new name" do
    [DownloaderFixtures::LIBRARY, DownloaderFixtures::PRELUDE, "lib/lean/libc.so.6", "lib/libc.so.6"].each do |path|
      Dir.mktmpdir do |dir|
        downloader, = installed(dir)
        File.write(File.join(downloader.toolchain_dir, path), "evil")
        expect(downloader.cached_binary).to be_nil
        expect(downloader.rejection).to include("#{path} differs")
      end
    end
  end

  it "rejects a symbolic link in place of a verified directory" do
    Dir.mktmpdir do |dir|
      downloader, binary = installed(dir)
      init = File.join(downloader.toolchain_dir, "lib/lean/Init")
      FileUtils.mv(init, File.join(dir, "Init"))
      File.symlink(File.join(dir, "Init"), init)
      expect(downloader.cached_binary).to be_nil
      FileUtils.rm(init)
      FileUtils.mv(File.join(dir, "Init"), init)
      expect(downloader.cached_binary).to eq(binary)
    end
  end

  it "accepts changes to files a proof run never loads" do
    Dir.mktmpdir do |dir|
      downloader, binary = installed(dir)
      File.write(File.join(downloader.toolchain_dir, "lib/lean/libLean.a"), "rebuilt")
      expect(downloader.cached_binary).to eq(binary)
    end
  end

  it "replaces a tampered cache when downloading is allowed" do
    Dir.mktmpdir do |dir|
      downloader, binary = installed(dir)
      original = File.read(binary)
      File.write(binary, "#!/bin/sh\necho tampered\n")
      expect(downloader.install!).to eq(binary)
      expect(File.read(binary)).to eq(original)
    end
  end

  it "refuses to cache an archive whose files do not match the pinned runtime digest" do
    Dir.mktmpdir do |dir|
      bytes, sha256, = build_archive(dir)
      downloader = described_class.new(toolchain_name: RSpecLean::Prover::Toolchain::NAME,
                                       cache_dir: File.join(dir, "cache"), asset: fake_asset(sha256, "f" * 64),
                                       http_fetcher: ->(_url, &c) { c.call(bytes) })
      expect { downloader.install! }.to raise_error(described_class::Error, /pinned runtime digest/)
      expect(File).not_to exist(downloader.toolchain_dir)
    end
  end
end

RSpec.describe RSpecLean::Prover::Downloader, "download_timeout" do
  include DownloaderFixtures

  let(:toolchain) { RSpecLean::Prover::Toolchain::NAME }

  it "stops a download that runs past download_timeout and caches nothing" do
    Dir.mktmpdir do |dir|
      bytes, sha256, runtime = build_archive(dir)
      slow = lambda do |_url, &chunk|
        bytes.each_char.each_slice(16) do |part|
          sleep 0.02
          chunk.call(part.join)
        end
      end
      downloader = described_class.new(toolchain_name: toolchain, cache_dir: File.join(dir, "cache"),
                                       asset: fake_asset(sha256, runtime), http_fetcher: slow,
                                       download_timeout: 0.05)
      expect { downloader.install! }.to raise_error(described_class::Error, /exceeded download_timeout/)
      expect(File).not_to exist(downloader.toolchain_dir)
    end
  end

  it "stops waiting for another process's install at download_timeout" do
    Dir.mktmpdir do |dir|
      bytes, sha256, runtime = build_archive(dir)
      downloader = described_class.new(toolchain_name: toolchain, cache_dir: File.join(dir, "cache"),
                                       asset: fake_asset(sha256, runtime),
                                       http_fetcher: ->(_url, &c) { c.call(bytes) }, download_timeout: 0.1)
      FileUtils.mkdir_p(File.dirname(downloader.toolchain_dir))
      File.open("#{downloader.toolchain_dir}.lock", File::RDWR | File::CREAT) do |other|
        other.flock(File::LOCK_EX)
        thread = Thread.new { downloader.install! }
        expect { thread.value }.to raise_error(described_class::Error, /exceeded download_timeout/)
      end
    end
  end

  it "rejects a download_timeout that is not a positive number" do
    [0, -1, "10"].each do |value|
      expect { described_class.new(toolchain_name: toolchain, cache_dir: "/tmp", download_timeout: value) }
        .to raise_error(ArgumentError, /download_timeout/)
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
