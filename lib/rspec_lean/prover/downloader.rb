# frozen_string_literal: true

require "digest"
require "fileutils"
require "net/http"
require "openssl"
require "rbconfig"
require "tmpdir"
require "uri"
require_relative "../errors"
require_relative "../version"
require_relative "release"
require_relative "zip_extractor"

module RSpecLean
  module Prover
    # Streams an HTTPS resource while following bounded HTTPS redirects.
    class HttpsFetcher
      MAX_REDIRECTS = 5
      OPEN_TIMEOUT = 30
      READ_TIMEOUT = 120
      NETWORK_ERRORS = [
        SocketError, SystemCallError, IOError, Timeout::Error,
        OpenSSL::SSL::SSLError, Net::HTTPError, Net::ProtocolError
      ].freeze

      def initialize(label:)
        @label = label
      end

      def call(url, redirects_left = MAX_REDIRECTS, &)
        uri = parse_https_uri!(url)
        perform_get(uri) { |response| handle_response(response, uri, redirects_left, &) }
      rescue Downloader::Error
        raise
      rescue URI::Error => e
        raise Downloader::Error, "Invalid Lean download URL: #{e.message}"
      rescue *NETWORK_ERRORS => e
        raise Downloader::Error, "Failed to download #{@label}: #{e.class}: #{e.message}"
      end

      private

      def perform_get(uri, &)
        Net::HTTP.start(uri.host, uri.port, use_ssl: true, verify_mode: OpenSSL::SSL::VERIFY_PEER,
                                            open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
          request = Net::HTTP::Get.new(uri)
          request["User-Agent"] = "rspec-lean/#{RSpecLean::VERSION}"
          http.request(request, &)
        end
      end

      def parse_https_uri!(url)
        uri = URI.parse(url.to_s)
        raise Downloader::Error, "Refusing non-HTTPS Lean download URL: #{url}" unless uri.is_a?(URI::HTTPS) && uri.host

        uri
      rescue URI::InvalidURIError => e
        raise Downloader::Error, "Invalid Lean download URL: #{e.message}"
      end

      def handle_response(response, uri, redirects_left, &)
        case response
        when Net::HTTPSuccess then response.read_body(&)
        when Net::HTTPRedirection then follow_redirect(response, uri, redirects_left, &)
        else raise Downloader::Error, "HTTP #{response.code} while downloading #{@label}"
        end
      end

      def follow_redirect(response, uri, redirects_left, &)
        raise Downloader::Error, "Too many redirects while downloading #{@label}" if redirects_left <= 0

        location = response["location"]
        raise Downloader::Error, "Redirect missing Location header while downloading #{@label}" if location.to_s.empty?

        call(URI.join(uri.to_s, location).to_s, redirects_left - 1, &)
      end
    end

    # Resolves the per-user cache directory across platforms and environment overrides.
    module CachePaths
      CACHE_DIR_ENV = "RSPEC_LEAN_CACHE_DIR"
      OFFLINE_ENV = "RSPEC_LEAN_OFFLINE"

      module_function

      def default_cache_dir(env: ENV, host_os: RbConfig::CONFIG["host_os"], home: nil)
        override = env[CACHE_DIR_ENV].to_s.strip
        return File.expand_path(override) unless override.empty?

        os = host_os.to_s.downcase
        return windows_cache_dir(env:, home:) if os.match?(/mswin|mingw|cygwin/)

        unix_cache_dir(env:, darwin: os.include?("darwin"), home:)
      end

      def windows_cache_dir(env:, home:)
        local_app_data = env["LOCALAPPDATA"].to_s.strip
        return File.join(local_app_data, "rspec-lean") unless local_app_data.empty?

        File.join(home || home_dir, ".cache", "rspec-lean")
      end

      def unix_cache_dir(env:, darwin:, home:)
        xdg = env["XDG_CACHE_HOME"].to_s.strip
        return File.join(File.expand_path(xdg), "rspec-lean") unless xdg.empty?

        base = home || home_dir
        File.join(base, darwin ? "Library/Caches" : ".cache", "rspec-lean")
      end

      def home_dir
        Dir.home
      rescue ArgumentError => e
        raise Downloader::Error, "Cannot determine the rspec-lean cache directory (#{e.message}); " \
                                 "set #{CACHE_DIR_ENV} or config.cache_dir"
      end

      def offline?(env: ENV) = env[OFFLINE_ENV].to_s.strip == "1"
    end

    # Downloads, verifies (SHA-256) and caches the pinned official Lean 4
    # release archive in the user's cache directory.
    class Downloader
      # Raised when Lean cannot be downloaded, verified or extracted.
      class Error < RSpecLean::Error; end

      CACHE_DIR_ENV = CachePaths::CACHE_DIR_ENV
      OFFLINE_ENV = CachePaths::OFFLINE_ENV
      MARKER_FILE = ".rspec-lean-sha256"

      def self.default_cache_dir(**) = CachePaths.default_cache_dir(**)
      def self.offline?(**) = CachePaths.offline?(**)

      attr_reader :cache_dir, :asset

      def initialize(toolchain_name:, cache_dir: nil, asset: nil, http_fetcher: nil)
        @toolchain_name = toolchain_name
        @cache_dir = File.expand_path(cache_dir || self.class.default_cache_dir)
        @asset = asset || Release.for_current_platform(toolchain_name:)
        @http_fetcher = http_fetcher || HttpsFetcher.new(label: @asset&.filename || toolchain_name)
      end

      def toolchain_dir
        File.join(@cache_dir, "toolchains", @toolchain_name.gsub("/", "--").gsub(":", "---"))
      end

      # Returns the cached lean binary path only when both the binary and the
      # verified SHA-256 marker match the pinned release digest.
      def cached_binary
        return nil unless @asset

        binary = File.join(toolchain_dir, @asset.binary_relative_path)
        marker = File.join(toolchain_dir, MARKER_FILE)
        usable_binary?(binary) && valid_marker?(marker) ? binary : nil
      end

      # Ensures the pinned Lean release is cached and verified, downloading it
      # if absent, and returns the path to the lean executable.
      def install!
        raise Error, unsupported_message unless @asset
        return cached_binary if cached_binary

        with_lock { cached_binary || download_and_install! }
      rescue SystemCallError, NotImplementedError => e
        raise Error, "Failed to install #{@asset.filename} into #{toolchain_dir}: #{e.message}"
      end

      private

      def usable_binary?(path)
        File.file?(path) && (windows? || File.executable?(path))
      end

      def valid_marker?(path)
        File.file?(path) && File.read(path, encoding: Encoding::UTF_8).strip == @asset.sha256
      rescue SystemCallError
        false
      end

      def windows? = File::ALT_SEPARATOR == "\\"

      def unsupported_message
        "No official Lean release archive is configured for #{@toolchain_name} on " \
          "#{RbConfig::CONFIG['host_os']} / #{RbConfig::CONFIG['host_cpu']}"
      end

      def with_lock
        FileUtils.mkdir_p(File.dirname(toolchain_dir))
        File.open("#{toolchain_dir}.lock", File::RDWR | File::CREAT, 0o600) do |lock|
          lock.flock(File::LOCK_EX)
          yield
        end
      end

      def download_and_install!
        parent = File.dirname(toolchain_dir)
        work = Dir.mktmpdir(".rspec-lean-download-", parent)
        stage = Dir.mktmpdir(".rspec-lean-stage-", parent)
        install_into_stage!(File.join(work, @asset.filename), stage)
        File.join(toolchain_dir, @asset.binary_relative_path)
      ensure
        FileUtils.rm_rf([work, stage].compact)
      end

      def install_into_stage!(archive, stage)
        verify_digest!(download_archive(@asset.url, archive))
        extract!(archive, stage)
        commit_stage!(stage)
      end

      def extract!(archive, stage)
        ZipExtractor.extract(archive, stage, strip_components: 1)
      rescue ZipExtractor::Error => e
        raise Error, "Failed to extract #{@asset.filename}: #{e.message}"
      end

      def download_archive(url, destination)
        digest = Digest::SHA256.new
        File.open(destination, "wb") do |file|
          @http_fetcher.call(url) do |chunk|
            digest.update(chunk)
            file.write(chunk)
          end
        end
        digest.hexdigest
      end

      def verify_digest!(actual)
        return if actual == @asset.sha256

        raise Error, "SHA-256 mismatch for #{@asset.filename}: expected #{@asset.sha256}, got #{actual}"
      end

      def commit_stage!(stage)
        staged_binary = File.join(stage, @asset.binary_relative_path)
        unless usable_binary?(staged_binary)
          raise Error, "Downloaded archive did not contain #{@asset.binary_relative_path}"
        end

        File.write(File.join(stage, MARKER_FILE), "#{@asset.sha256}\n")
        File.chmod(0o755, stage) unless windows?
        FileUtils.rm_rf(toolchain_dir)
        File.rename(stage, toolchain_dir)
      end
    end
  end
end
