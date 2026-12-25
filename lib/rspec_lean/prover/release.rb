# frozen_string_literal: true

require "rbconfig"

module RSpecLean
  module Prover
    # Pinned official Lean 4 release archives and SHA-256 checksums for the
    # toolchain shipped in `lean-toolchain`.
    module Release
      # Release asset metadata for one host platform.
      Asset = Data.define(:version, :platform, :filename, :url, :sha256, :binary_relative_path, :runtime_sha256)

      BASE_URL = "https://github.com/leanprover/lean4/releases/download"
      # Lean 4 release pinned in lean-toolchain (leanprover/lean4:v<release>).
      PINNED_RELEASE = "4.37.1"
      # SHA-256 digests of the official GitHub Release .zip archives for v4.37.1.
      ASSETS = {
        "darwin" => "eca187bcedcdd372d6c675cda394c6005b36194c7bcc3e4ecd5799b308e7f156",
        "darwin_aarch64" => "9a8b6e4ada5a92736a48dbb841fe7ce8a87a716adaa1b55cf84734e6c73f409d",
        "linux" => "989267d989e6fa830df3106dc5fccddc97abf63e3ad9e19e697f47df62e5094c",
        "linux_aarch64" => "8cb24d17a0aeab2d3d81b2113e31775e5130a5b0da61afd6f1f1675371ca2f21",
        "windows" => "9d68c16e1b2c98cc7ffd6540ffaa1c4bc58cb0690263a7d7c892fe9d329df463"
      }.freeze
      # SHA-256 digests of the RuntimeManifest records built from each archive
      # above after extraction. A cached toolchain must still match them every
      # time it is used.
      RUNTIME_DIGESTS = {
        "darwin" => "f689f2cd09a87e65218ecb1a39967c8949e166e07eacf6521e3e36eedece060a",
        "darwin_aarch64" => "281cab3e20535060110d6a354330056092901ee9f34a554b778a257ae03727a9",
        "linux" => "3f5a41687aac93f5e43ab3f5834d4ca8e87bdc223743e684a5234a50d93b4d91",
        "linux_aarch64" => "00dcd3747c7c5fc92358cfdbca36d6c43067982643d068d97e5db92d6be960a9",
        "windows" => "a68b1ba3b23073c54c2112df9e08d8f919a9e14d91a80b326bcee5d4056728c3"
      }.freeze

      module_function

      # Parses the version string from a `leanprover/lean4:vX.Y.Z` toolchain name.
      def version_from_toolchain(name)
        match = name.to_s.strip.match(%r{\Aleanprover/lean4:v(\d+\.\d+\.\d+(?:-[A-Za-z0-9.]+)?)\z})
        match && match[1]
      end

      # Maps Ruby's host_os and host_cpu to a Lean 4 release platform identifier,
      # or nil when no official archive is published for the host.
      def platform(host_os: RbConfig::CONFIG["host_os"], host_cpu: RbConfig::CONFIG["host_cpu"])
        os = host_os.to_s.downcase
        cpu = host_cpu.to_s.downcase
        arm64 = cpu.match?(/\A(?:aarch64|arm64)\z/)
        x64 = cpu.match?(/\A(?:x86_64|x64|amd64)\z/)

        platform_for(os, arm64:, x64:)
      end

      # Returns the pinned Asset for the given platform, or nil if unsupported.
      def asset_for(platform_name, toolchain_name:)
        version = version_from_toolchain(toolchain_name)
        sha256 = version == PINNED_RELEASE ? ASSETS[platform_name] : nil
        runtime_sha256 = RUNTIME_DIGESTS[platform_name]
        return nil unless sha256 && runtime_sha256

        filename = "lean-#{version}-#{platform_name}.zip"
        binary = platform_name == "windows" ? "bin/lean.exe" : "bin/lean"
        Asset.new(version:, platform: platform_name, filename:, url: "#{BASE_URL}/v#{version}/#{filename}",
                  sha256:, binary_relative_path: binary, runtime_sha256:)
      end

      def for_current_platform(toolchain_name:, host_os: RbConfig::CONFIG["host_os"],
                               host_cpu: RbConfig::CONFIG["host_cpu"])
        name = platform(host_os:, host_cpu:)
        name && asset_for(name, toolchain_name:)
      end

      def platform_for(os, arm64:, x64:)
        case os
        when /darwin/ then darwin_platform(arm64:, x64:)
        when /linux/ then linux_platform(arm64:, x64:)
        when /mswin|mingw|cygwin/ then x64 ? "windows" : nil
        end
      end

      def darwin_platform(arm64:, x64:)
        return "darwin_aarch64" if arm64

        "darwin" if x64
      end

      def linux_platform(arm64:, x64:)
        return "linux_aarch64" if arm64

        "linux" if x64
      end
    end
  end
end
