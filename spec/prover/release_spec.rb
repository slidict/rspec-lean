# frozen_string_literal: true

require "rspec_lean/prover/release"
require "rspec_lean/prover/toolchain"

RSpec.describe RSpecLean::Prover::Release, "pinned checksums" do
  it "pins checksums for the exact version in lean-toolchain" do
    toolchain = RSpecLean::Prover::Toolchain::NAME
    expect(described_class.version_from_toolchain(toolchain)).to eq(described_class::PINNED_RELEASE)
    expect(described_class::ASSETS.keys)
      .to contain_exactly("darwin", "darwin_aarch64", "linux", "linux_aarch64", "windows")
    expect(described_class::ASSETS.values).to all(match(/\A[0-9a-f]{64}\z/))
    expect(described_class::RUNTIME_DIGESTS.keys).to match_array(described_class::ASSETS.keys)
    expect(described_class::RUNTIME_DIGESTS.values).to all(match(/\A[0-9a-f]{64}\z/))
  end

  it "builds the official GitHub Release asset metadata per platform" do
    toolchain = RSpecLean::Prover::Toolchain::NAME
    linux = described_class.asset_for("linux", toolchain_name: toolchain)
    expect(linux.url).to eq("https://github.com/leanprover/lean4/releases/download/v4.37.1/lean-4.37.1-linux.zip")
    expect(linux.binary_relative_path).to eq("bin/lean")

    windows = described_class.asset_for("windows", toolchain_name: toolchain)
    expect([windows.filename, windows.binary_relative_path]).to eq(["lean-4.37.1-windows.zip", "bin/lean.exe"])
    expect(described_class.asset_for("linux", toolchain_name: "leanprover/lean4:v9.9.9")).to be_nil
  end
end

RSpec.describe RSpecLean::Prover::Release, ".platform" do
  it "maps supported host_os and host_cpu pairs to official release platforms" do
    cases = {
      %w[linux-gnu x86_64] => "linux",
      %w[linux-musl aarch64] => "linux_aarch64",
      %w[darwin23 x86_64] => "darwin",
      %w[darwin24 arm64] => "darwin_aarch64",
      %w[mingw32 x64] => "windows",
      %w[mswin64 x86_64] => "windows",
      %w[freebsd14 x86_64] => nil,
      %w[linux-gnu riscv64] => nil,
      %w[mingw32 aarch64] => nil
    }
    cases.each { |(host_os, host_cpu), expected| expect(described_class.platform(host_os:, host_cpu:)).to eq(expected) }
  end
end
