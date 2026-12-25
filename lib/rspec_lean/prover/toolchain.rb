# frozen_string_literal: true

require_relative "downloader"

module RSpecLean
  module Prover
    # Finds the Lean binary to run. An elan proxy would pick a toolchain from the
    # working directory or any parent, which another user can plant in a shared
    # temporary directory, and would download a missing one. elan has no switch
    # that keeps it offline, so a proxy is replaced by the pinned toolchain's own
    # binary. When the default `lean` command is missing, a verified release
    # cached or downloaded by Downloader is used unless auto-download is disabled.
    module Toolchain
      # The toolchain the gem is tested with, shipped as its lean-toolchain file.
      NAME = File.read(File.expand_path("../../../lean-toolchain", __dir__)).strip.freeze
      DEFAULT_COMMAND = "lean"

      module_function

      # Returns [:run, path] or [:missing, message].
      def resolve(lean, auto_download: nil, cache_dir: nil, downloader: nil)
        path = locate(lean)
        return resolve_installed(lean, path, auto_download:, cache_dir:, downloader:) if path
        return [:run, lean] unless default_command?(lean)

        resolve_cached_or_download(lean, auto_download:, cache_dir:, downloader:)
      end

      # Downloads, verifies and caches the pinned Lean release, returning the
      # path to the lean executable.
      def install!(cache_dir: nil, downloader: nil)
        build_downloader(cache_dir:, downloader:).install!
      end

      # elan's directory name for a toolchain: "/" becomes "--" and ":" becomes "---".
      def directory = NAME.gsub("/", "--").gsub(":", "---")

      def locate(command)
        return command if command.match?(%r{[/\\]})

        ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).each do |dir|
          extensions.each do |ext|
            candidate = File.join(dir, "#{command}#{ext}")
            return candidate if File.file?(candidate) && File.executable?(candidate)
          end
        end
        nil
      end

      def extensions
        File::ALT_SEPARATOR == "\\" ? ENV.fetch("PATHEXT", ".EXE").split(File::PATH_SEPARATOR) : [""]
      end

      # elan installs its proxies as links to itself in the same directory.
      def elan_proxy?(path)
        elan = File.join(File.dirname(path), "elan#{File.extname(path)}")
        File.file?(elan) && File.identical?(path, elan)
      end

      def default_command?(lean)
        lean == DEFAULT_COMMAND
      end

      # RSPEC_LEAN_OFFLINE=1 disables downloads even when auto_download is true.
      def auto_download_enabled?(auto_download)
        auto_download != false && !Downloader.offline?
      end

      def build_downloader(cache_dir:, downloader:)
        downloader || Downloader.new(toolchain_name: NAME, cache_dir:)
      end

      def resolve_installed(lean, path, auto_download:, cache_dir:, downloader:)
        return [:run, lean] unless elan_proxy?(path)

        binary = File.join(File.dirname(path, 2), "toolchains", directory, "bin", File.basename(path))
        return [:run, binary] if File.file?(binary)

        missing = "Lean toolchain #{NAME} is not installed; run `elan toolchain install #{NAME}`"
        return [:missing, missing] unless default_command?(lean)

        resolve_cached_or_download(lean, auto_download:, cache_dir:, downloader:, fallback_missing: missing)
      end

      def resolve_cached_or_download(lean, auto_download:, cache_dir:, downloader:, fallback_missing: nil)
        client = build_downloader(cache_dir:, downloader:)
        cached = client.cached_binary
        return [:run, cached] if cached

        unless auto_download_enabled?(auto_download)
          return fallback_missing ? [:missing, fallback_missing] : [:run, lean]
        end

        [:run, client.install!]
      rescue Downloader::Error => e
        [:missing, e.message]
      end
    end
  end
end
