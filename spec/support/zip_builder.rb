# frozen_string_literal: true

require "zlib"

# Minimal ZIP writer for deterministic extractor tests without external tools.
module ZipBuilder
  Item = Data.define(:name, :compression, :crc, :comp_size, :uncomp_size, :offset, :mode)

  module_function

  def write(path, entries, zip64: false)
    File.open(path, "wb") do |io|
      records = entries.map { |entry| write_entry(io, entry, zip64:) }
      cd_offset = io.pos
      records.each { |record| io.write(record) }
      write_eocd(io, records.size, io.pos - cd_offset, cd_offset, zip64:)
    end
  end

  def write_entry(io, entry, zip64:)
    item, compressed = prepare_item(io.pos, entry)
    write_local_file(io, item, compressed)
    build_cd_record(item, zip64:)
  end

  def prepare_item(offset, entry)
    data = entry.fetch(:data, "").b
    compression = entry.fetch(:method, 8)
    compressed = compression == 8 ? deflate(data) : data
    item = Item.new(name: entry.fetch(:name).b, compression:, crc: entry.fetch(:crc32, Zlib.crc32(data)),
                    comp_size: compressed.bytesize, uncomp_size: data.bytesize, offset:,
                    mode: entry.fetch(:mode, 0o100644))
    [item, compressed]
  end

  def write_local_file(io, item, compressed)
    fields = ["PK\x03\x04".b, 20, 0, item.compression, 0, 0, item.crc, item.comp_size, item.uncomp_size,
              item.name.bytesize, 0]
    io.write(fields.pack("a4vvvvvVVVvv"))
    io.write(item.name)
    io.write(compressed)
  end

  def build_cd_record(item, zip64:)
    extra, comp, uncomp, offset = cd_sizes(item, zip64:)
    fields = ["PK\x01\x02".b, 0x0314, 20, 0, item.compression, 0, 0, item.crc, comp, uncomp,
              item.name.bytesize, extra.bytesize, 0, 0, 0, item.mode << 16, offset]
    fields.pack("a4vvvvvvVVVvvvvvVV") + item.name + extra
  end

  def cd_sizes(item, zip64:)
    return ["".b, item.comp_size, item.uncomp_size, item.offset] unless zip64

    extra = [0x0001, 24, item.uncomp_size, item.comp_size, item.offset].pack("vvQ<Q<Q<")
    [extra, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF]
  end

  def write_eocd(io, count, cd_size, cd_offset, zip64:)
    if zip64
      z64_offset = io.pos
      io.write(["PK\x06\x06".b, 44, 45, 45, 0, 0, count, count, cd_size, cd_offset].pack("a4Q<vvVVQ<Q<Q<Q<"))
      io.write(["PK\x06\x07".b, 0, z64_offset, 1].pack("a4VQ<V"))
      io.write(["PK\x05\x06".b, 0, 0, 0xFFFF, 0xFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0].pack("a4vvvvVVv"))
    else
      io.write(["PK\x05\x06".b, 0, 0, count, count, cd_size, cd_offset, 0].pack("a4vvvvVVv"))
    end
  end

  def deflate(data)
    deflater = Zlib::Deflate.new(Zlib::DEFAULT_COMPRESSION, -Zlib::MAX_WBITS)
    deflater.deflate(data, Zlib::FINISH)
  ensure
    deflater&.close
  end
end
