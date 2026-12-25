# frozen_string_literal: true

require "openssl"

module RSpecLean
  module Prover
    # Per-file SHA-256 records of the part of a Lean release that a proof run
    # can load. A cached toolchain is trusted only while these records, rebuilt
    # from the files on disk, hash to the digest pinned in Release for its
    # platform, so a file replaced in a shared cache is detected before Lean runs.
    #
    # Covered entries:
    # - every non-directory entry directly inside a directory the dynamic loader
    #   searches (`bin`, `lib`, `lib/lean`), so a library planted under any name
    #   there is detected; and
    # - every entry under `lib/lean/Init` plus `lib/lean/Init.*`, the prelude
    #   modules a generated Proof.lean loads.
    #
    # Contents are hashed for the lean executable, shared libraries and prelude
    # modules. Other covered files, such as static archives and unrelated tools,
    # are never loaded by a proof run and are recorded by name only. Symbolic
    # links are recorded by their target and never followed.
    module RuntimeManifest
      FILE_NAME = ".rspec-lean-files"
      SEARCH_DIRS = %w[bin lib lib/lean].freeze
      PRELUDE_DIR = "lib/lean/Init"
      PRELUDE_PREFIX = "lib/lean/Init."
      SHARED_LIBRARY = /\.(?:so|dylib|dll)(?:\.|\z)/i
      NAME_ONLY = "-"
      CHUNK = 1 << 20

      module_function

      # The canonical record text: one "<kind> <hash or target> <path>" line per
      # covered entry, sorted by path.
      def build(root, binary_relative_path)
        paths(root).map { |path| record(root, path, binary_relative_path) }.join
      end

      def digest(text) = OpenSSL::Digest.hexdigest("SHA256", text)

      # OpenSSL hashes several times faster than Ruby's Digest::SHA256.
      def file_digest(path)
        digest = OpenSSL::Digest.new("SHA256")
        File.open(path, "rb") do |io|
          buffer = +""
          digest.update(buffer) while io.read(CHUNK, buffer)
        end
        digest.hexdigest
      end

      # Returns the first path whose record differs between two record texts.
      def first_difference(expected, actual)
        want = index(expected)
        have = index(actual)
        (want.keys | have.keys).sort.find { |path| want[path] != have[path] }
      end

      def paths(root)
        found = SEARCH_DIRS.flat_map { |dir| direct_entries(root, dir) }
        found.concat(tree_entries(root, PRELUDE_DIR))
        found.uniq.sort
      end

      def direct_entries(root, dir)
        base = File.join(root, dir)
        return [] unless File.directory?(base) && !File.symlink?(base)

        Dir.children(base).map { |name| "#{dir}/#{name}" }.reject { |path| real_directory?(root, path) }
      end

      def tree_entries(root, dir)
        base = File.join(root, dir)
        return [dir] if File.symlink?(base)
        return [] unless File.directory?(base)

        Dir.children(base).flat_map do |name|
          path = "#{dir}/#{name}"
          real_directory?(root, path) ? tree_entries(root, path) : [path]
        end
      end

      def real_directory?(root, path)
        File.lstat(File.join(root, path)).directory?
      end

      def record(root, path, binary_relative_path)
        full = File.join(root, path)
        stat = File.lstat(full)
        return "link #{File.readlink(full)} #{path}\n" if stat.symlink?
        return "other #{NAME_ONLY} #{path}\n" unless stat.file?

        hash = loaded?(path, binary_relative_path) ? file_digest(full) : NAME_ONLY
        "file #{hash} #{path}\n"
      end

      def loaded?(path, binary_relative_path)
        path == binary_relative_path || path.start_with?("#{PRELUDE_DIR}/", PRELUDE_PREFIX) ||
          File.basename(path).match?(SHARED_LIBRARY)
      end

      def index(text)
        text.to_s.each_line.to_h { |line| [line.chomp.split(" ", 3).last, line] }
      end
    end
  end
end
