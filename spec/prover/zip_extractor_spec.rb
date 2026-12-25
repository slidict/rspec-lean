# frozen_string_literal: true

require "tmpdir"
require "rspec_lean/prover/zip_extractor"
require_relative "../support/zip_builder"

RSpec.describe RSpecLean::Prover::ZipExtractor, "extraction" do
  it "extracts deflated and stored files, strips top directory, and preserves executable bits" do
    Dir.mktmpdir do |dir|
      archive = File.join(dir, "sample.zip")
      dest = File.join(dir, "out")
      ZipBuilder.write(archive, [
                         { name: "lean-4.37.1-linux/", data: "", method: 0, mode: 0o040755 },
                         { name: "lean-4.37.1-linux/bin/lean", data: "#!/bin/sh\n", method: 8, mode: 0o100755 },
                         { name: "lean-4.37.1-linux/lib/data.txt", data: "hello", method: 0, mode: 0o100644 }
                       ])
      described_class.extract(archive, dest, strip_components: 1)
      expect(File.executable?(File.join(dest, "bin/lean"))).to be(true)
      expect(File.read(File.join(dest, "lib/data.txt"))).to eq("hello")
    end
  end

  it "extracts ZIP64 archives" do
    Dir.mktmpdir do |dir|
      archive = File.join(dir, "zip64.zip")
      dest = File.join(dir, "out")
      ZipBuilder.write(archive, [{ name: "root/bin/lean", data: "zip64-ok", method: 8, mode: 0o100755 }], zip64: true)
      described_class.extract(archive, dest, strip_components: 1)
      expect(File.read(File.join(dest, "bin/lean"))).to eq("zip64-ok")
    end
  end
end

RSpec.describe RSpecLean::Prover::ZipExtractor, "symlinks" do
  it "extracts safe relative symlinks and rejects escaping symlinks" do
    Dir.mktmpdir do |dir|
      archive = File.join(dir, "links.zip")
      dest = File.join(dir, "out")
      ZipBuilder.write(archive, [
                         { name: "root/lib/real.so", data: "lib", method: 0, mode: 0o100644 },
                         { name: "root/lib/alias.so", data: "real.so", method: 0, mode: 0o120777 }
                       ])
      described_class.extract(archive, dest, strip_components: 1)
      expect(File.readlink(File.join(dest, "lib/alias.so"))).to eq("real.so")

      bad = File.join(dir, "bad-link.zip")
      ZipBuilder.write(bad, [{ name: "root/lib/escape", data: "../../../etc/passwd", method: 0, mode: 0o120777 }])
      expect { described_class.extract(bad, File.join(dir, "bad"), strip_components: 1) }
        .to raise_error(described_class::Error, /escapes destination/)
    end
  end
end

RSpec.describe RSpecLean::Prover::ZipExtractor, "safety" do
  it "rejects path traversal, absolute paths, and CRC mismatches" do
    Dir.mktmpdir do |dir|
      [["../evil.txt", /Path traversal/], ["/etc/passwd", /Absolute path/]].each_with_index do |(name, pattern), index|
        archive = File.join(dir, "bad-#{index}.zip")
        ZipBuilder.write(archive, [{ name:, data: "x", method: 0 }])
        expect { described_class.extract(archive, File.join(dir, "out-#{index}")) }
          .to raise_error(described_class::Error, pattern)
      end
      corrupt = File.join(dir, "corrupt.zip")
      ZipBuilder.write(corrupt, [{ name: "root/bin/lean", data: "hello", method: 8, crc32: 0xDEADBEEF }])
      expect { described_class.extract(corrupt, File.join(dir, "out-corrupt"), strip_components: 1) }
        .to raise_error(described_class::Error, /CRC mismatch/)
    end
  end
end

RSpec.describe RSpecLean::Prover::ZipExtractor, "chained symlinks" do
  it "rejects a symlink that escapes through an earlier symlink" do
    Dir.mktmpdir do |dir|
      archive = File.join(dir, "chain.zip")
      dest = File.join(dir, "out")
      ZipBuilder.write(archive, [
                         { name: "root/s", data: ".", method: 0, mode: 0o120777 },
                         { name: "root/s/x", data: "..", method: 0, mode: 0o120777 },
                         { name: "root/x/evil", data: "pwned", method: 0, mode: 0o100644 }
                       ])
      expect { described_class.extract(archive, dest, strip_components: 1) }
        .to raise_error(described_class::Error, /escapes destination/)
      expect(File.exist?(File.join(dir, "evil"))).to be(false)
    end
  end
end

RSpec.describe RSpecLean::Prover::ZipExtractor, "malformed archives" do
  it "rejects a truncated end-of-central-directory record" do
    Dir.mktmpdir do |dir|
      archive = File.join(dir, "truncated.zip")
      File.binwrite(archive, ("\0" * 32).b + "PK\x05\x06".b)
      expect { described_class.extract(archive, File.join(dir, "out")) }
        .to raise_error(described_class::Error, /Truncated/)
    end
  end
end
