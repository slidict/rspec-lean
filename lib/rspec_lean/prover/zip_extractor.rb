# frozen_string_literal: true

require "fileutils"
require "zlib"
require_relative "../errors"

module RSpecLean
  module Prover
    # Reads ZIP/ZIP64 central directory records from an open binary IO.
    class ZipCentralDirectory
      EOCD_SIG = "PK\x05\x06".b
      ZIP64_LOCATOR_SIG = "PK\x06\x07".b
      ZIP64_EOCD_SIG = "PK\x06\x06".b
      CD_SIG = "PK\x01\x02".b

      Entry = Data.define(:name, :compression, :crc32, :compressed_size, :uncompressed_size,
                          :local_offset, :version_made_by, :external_attr)

      def self.read(io)
        new(io).read
      end

      def initialize(io)
        @io = io
      end

      def read
        cd_offset, count = locate
        @io.seek(cd_offset)
        Array.new(count) { read_entry }
      end

      private

      def locate
        size = @io.size
        raise ZipExtractor::Error, "ZIP archive is too small" if size < 22

        tail, base = read_tail(size)
        pos = tail.rindex(EOCD_SIG) or raise ZipExtractor::Error, "ZIP end-of-central-directory record not found"
        raise ZipExtractor::Error, "Truncated ZIP end-of-central-directory record" if tail.bytesize - pos < 22

        entries, offset = tail.byteslice(pos + 10, 10).unpack("vx4V")
        cd_offset, count = entries == 0xFFFF || offset == 0xFFFFFFFF ? read_zip64(base + pos) : [offset, entries]
        # Each central directory record takes at least 46 bytes.
        raise ZipExtractor::Error, "ZIP central directory is out of bounds" if cd_offset + (count * 46) > size

        [cd_offset, count]
      end

      def read_tail(size)
        tail_size = [size, 65_557].min
        base = size - tail_size
        @io.seek(base)
        [@io.read(tail_size), base]
      end

      def read_zip64(eocd_offset)
        raise ZipExtractor::Error, "ZIP64 locator missing" if eocd_offset < 20

        @io.seek(eocd_offset - 20)
        locator = @io.read(20)
        raise ZipExtractor::Error, "ZIP64 locator signature mismatch" unless locator.start_with?(ZIP64_LOCATOR_SIG)

        read_zip64_eocd(locator.byteslice(8, 8).unpack1("Q<"))
      end

      def read_zip64_eocd(offset)
        @io.seek(offset)
        header = @io.read(56)
        unless header&.bytesize == 56 && header.start_with?(ZIP64_EOCD_SIG)
          raise ZipExtractor::Error, "ZIP64 EOCD signature mismatch"
        end

        total_entries, cd_offset = header.byteslice(32, 24).unpack("Q<x8Q<")
        [cd_offset, total_entries]
      end

      def read_entry
        header = @io.read(46)
        raise ZipExtractor::Error, "Truncated ZIP central directory header" unless header&.bytesize == 46
        raise ZipExtractor::Error, "Invalid ZIP central directory signature" unless header.start_with?(CD_SIG)

        parse_entry(header.byteslice(4, 42).unpack("vx4vx4VVVvvvx4VV"))
      end

      def parse_entry(fields)
        made_by, compression, crc32, comp, uncomp, name_len, extra_len, comment_len, ext_attr, offset = fields
        name, extra = read_entry_strings(name_len, extra_len, comment_len)
        uncomp, comp, offset = resolve_zip64(extra, uncomp, comp, offset)
        Entry.new(name: name.force_encoding(Encoding::UTF_8), compression:, crc32:, compressed_size: comp,
                  uncompressed_size: uncomp, local_offset: offset, version_made_by: made_by, external_attr: ext_attr)
      end

      def read_entry_strings(name_len, extra_len, comment_len)
        name = @io.read(name_len)
        extra = @io.read(extra_len)
        @io.seek(comment_len, IO::SEEK_CUR) if comment_len.positive?
        unless name&.bytesize == name_len && extra&.bytesize == extra_len
          raise ZipExtractor::Error, "Truncated ZIP entry metadata"
        end

        [name, extra]
      end

      def resolve_zip64(extra, uncomp, comp, offset)
        return [uncomp, comp, offset] unless [uncomp, comp, offset].include?(0xFFFFFFFF)

        data = find_extra(extra, 0x0001) or raise ZipExtractor::Error, "Missing ZIP64 extra field"
        cursor = 0
        uncomp, cursor = read_u64(data, cursor) if uncomp == 0xFFFFFFFF
        comp, cursor = read_u64(data, cursor) if comp == 0xFFFFFFFF
        offset, = read_u64(data, cursor) if offset == 0xFFFFFFFF
        [uncomp, comp, offset]
      end

      def read_u64(data, cursor)
        chunk = data.byteslice(cursor, 8)
        raise ZipExtractor::Error, "Truncated ZIP64 extra field" unless chunk&.bytesize == 8

        [chunk.unpack1("Q<"), cursor + 8]
      end

      def find_extra(extra, target_id)
        idx = 0
        while idx + 4 <= extra.bytesize
          field_id, length = extra.byteslice(idx, 4).unpack("vv")
          return extra.byteslice(idx + 4, length) if field_id == target_id

          idx += 4 + length
        end
        nil
      end
    end

    # Streams stored or deflated bytes from a ZIP local file entry while
    # validating CRC-32.
    module ZipEntryStream
      LOCAL_SIG = "PK\x03\x04".b
      METHOD_STORE = 0
      METHOD_DEFLATE = 8
      CHUNK_SIZE = 64 * 1024

      module_function

      def copy(io, entry, out)
        seek_data(io, entry)
        crc = 0
        stream(io, entry) do |chunk|
          crc = Zlib.crc32(chunk, crc)
          out << chunk
        end
        raise ZipExtractor::Error, "CRC mismatch for #{entry.name}" unless crc == entry.crc32

        out
      end

      def seek_data(io, entry)
        io.seek(entry.local_offset)
        header = io.read(30)
        unless header&.bytesize == 30 && header.start_with?(LOCAL_SIG)
          raise ZipExtractor::Error, "Invalid local file header for #{entry.name}"
        end

        name_len, extra_len = header.byteslice(26, 4).unpack("vv")
        io.seek(name_len + extra_len, IO::SEEK_CUR)
      end

      def stream(io, entry, &)
        case entry.compression
        when METHOD_STORE then stream_stored(io, entry.compressed_size, &)
        when METHOD_DEFLATE then stream_deflated(io, entry.compressed_size, &)
        else raise ZipExtractor::Error, "Unsupported ZIP compression method #{entry.compression} for #{entry.name}"
        end
      end

      def stream_stored(io, remaining)
        while remaining.positive?
          chunk = io.read([remaining, CHUNK_SIZE].min)
          raise ZipExtractor::Error, "Unexpected EOF while reading stored ZIP entry" unless chunk && !chunk.empty?

          remaining -= chunk.bytesize
          yield chunk
        end
      end

      def stream_deflated(io, remaining, &)
        inflater = Zlib::Inflate.new(-Zlib::MAX_WBITS)
        inflate_chunks(io, remaining, inflater, &)
        inflater.finish(&)
      rescue Zlib::Error => e
        raise ZipExtractor::Error, "Corrupt compressed data in ZIP archive: #{e.message}"
      ensure
        inflater&.close unless inflater&.closed?
      end

      def inflate_chunks(io, remaining, inflater, &)
        while remaining.positive?
          chunk = io.read([remaining, CHUNK_SIZE].min)
          raise ZipExtractor::Error, "Unexpected EOF while reading deflated ZIP entry" unless chunk && !chunk.empty?

          remaining -= chunk.bytesize
          inflater.inflate(chunk, &)
        end
      end
    end

    # Pure-Ruby ZIP/ZIP64 extractor backed by Ruby's standard zlib library.
    # Avoids requiring external tools (unzip, zstd, tar) or extra gems across
    # Linux, macOS and Windows.
    class ZipExtractor
      # Raised when an archive is malformed, unsupported or tries to escape dest.
      class Error < RSpecLean::Error; end

      UNIX_SYSTEM = 3
      SYMLINK_MASK = 0o170000
      SYMLINK_TYPE = 0o120000

      # The optional block runs before each entry, so a caller can abort a long
      # extraction by raising from it.
      def self.extract(archive_path, destination, strip_components: 0, &)
        new(archive_path, destination, strip_components:).extract(&)
      end

      def initialize(archive_path, destination, strip_components: 0)
        @archive_path = archive_path
        @destination = File.expand_path(destination)
        @strip_components = strip_components
      end

      def extract
        FileUtils.mkdir_p(@destination)
        File.open(@archive_path, "rb") do |io|
          ZipCentralDirectory.read(io).each do |entry|
            yield if block_given?
            extract_entry(io, entry)
          end
        end
      end

      private

      def extract_entry(io, entry)
        relative = safe_relative_path(entry.name)
        return unless relative

        target = File.expand_path(relative, @destination)
        ensure_within_destination!(target)
        return FileUtils.mkdir_p(target) if entry.name.end_with?("/")

        FileUtils.mkdir_p(File.dirname(target))
        symlink?(entry) ? extract_symlink(io, entry, target) : extract_file(io, entry, target, relative)
      end

      def safe_relative_path(raw_name)
        normalized = validate_raw_name!(raw_name)
        parts = normalized.split("/").reject(&:empty?)
        raise Error, "Path traversal in ZIP entry: #{raw_name}" if parts.include?("..")

        stripped = parts.drop(@strip_components)
        stripped.empty? ? nil : stripped.join("/")
      end

      def validate_raw_name!(raw_name)
        raise Error, "Invalid path encoding in ZIP entry" unless raw_name.valid_encoding?
        raise Error, "NUL byte in ZIP entry path" if raw_name.include?("\0")

        normalized = raw_name.tr("\\", "/")
        if normalized.start_with?("/") || normalized.match?(/\A[A-Za-z]:/)
          raise Error, "Absolute path in ZIP entry: #{raw_name}"
        end

        normalized
      end

      def ensure_within_destination!(path)
        return if path == @destination || path.start_with?("#{@destination}/")

        raise Error, "ZIP entry escapes destination: #{path}"
      end

      def symlink?(entry)
        unix_mode(entry)&.then { |mode| (mode & SYMLINK_MASK) == SYMLINK_TYPE } || false
      end

      def unix_mode(entry)
        return nil unless (entry.version_made_by >> 8) == UNIX_SYSTEM

        mode = (entry.external_attr >> 16) & 0xFFFF
        mode.positive? ? mode : nil
      end

      def extract_symlink(io, entry, target)
        link_target = ZipEntryStream.copy(io, entry, +"".b).force_encoding(Encoding::UTF_8)
        raise Error, "Absolute symlink target in ZIP: #{link_target}" if link_target.start_with?("/")

        ensure_link_within_destination!(link_target, target)
        FileUtils.rm_f(target)
        File.symlink(link_target, target)
      end

      # A lexical check alone is not enough: an earlier symlink entry can make a
      # later path resolve outside the destination (e.g. "s" -> "." followed by
      # "s/x" -> ".."). Leading ".." components are resolved against the real
      # parent directory, and ".." after a named component, which could step
      # back out through a symlink, is rejected.
      def ensure_link_within_destination!(link_target, target)
        parts = link_target.tr("\\", "/").split("/").reject { |part| part.empty? || part == "." }
        leading = parts.take_while { |part| part == ".." }
        if parts.drop(leading.size).include?("..")
          raise Error, "Symlink target with non-leading '..' in ZIP: #{link_target}"
        end

        root = File.realpath(@destination)
        resolved = File.expand_path(parts.join("/"), File.realpath(File.dirname(target)))
        return if resolved == root || resolved.start_with?("#{root}/")

        raise Error, "ZIP symlink escapes destination: #{link_target}"
      end

      def extract_file(io, entry, target, relative)
        File.open(target, "wb") { |out| ZipEntryStream.copy(io, entry, out) }
        apply_permissions(entry, target, relative)
      end

      def apply_permissions(entry, target, relative)
        return if File::ALT_SEPARATOR == "\\"

        perms = unix_mode(entry)&.then { |mode| mode & 0o777 }
        perms ||= relative.start_with?("bin/") ? 0o755 : 0o644
        perms |= 0o111 if relative.start_with?("bin/")
        File.chmod(perms, target)
      end
    end
  end
end
