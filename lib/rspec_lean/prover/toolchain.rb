# frozen_string_literal: true

module RSpecLean
  module Prover
    # Finds the Lean binary to run. An elan proxy would pick a toolchain from the
    # working directory or any parent, which another user can plant in a shared
    # temporary directory, and would download a missing one. elan has no switch
    # that keeps it offline, so a proxy is replaced by the pinned toolchain's own
    # binary, and a toolchain that is not installed is reported instead.
    module Toolchain
      # The toolchain the gem is tested with, shipped as its lean-toolchain file.
      NAME = File.read(File.expand_path("../../../lean-toolchain", __dir__)).strip.freeze

      module_function

      # Returns [:run, path] or [:missing, message].
      def resolve(lean)
        path = locate(lean)
        return [:run, lean] unless path && elan_proxy?(path)

        binary = File.join(File.dirname(path, 2), "toolchains", directory, "bin", File.basename(path))
        return [:run, binary] if File.file?(binary)

        [:missing, "Lean toolchain #{NAME} is not installed; run `elan toolchain install #{NAME}`"]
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
    end
  end
end
