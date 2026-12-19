# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# Each adapter reads the engine's version file. A file it cannot read must fail
# loudly, not give a nil version that later reads as a mismatch.
RSpec.describe "Adapter version files" do
  root = File.expand_path("..", __dir__)

  %w[rspec minitest].each do |adapter|
    it "#{adapter} raises when the engine's version file has no VERSION it can read" do
      version_file = "lib/#{adapter}/lean/version.rb"
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "lib/#{adapter}/lean"))
        FileUtils.mkdir_p(File.join(dir, "lib/rspec_lean"))
        FileUtils.cp(File.join(root, version_file), File.join(dir, version_file))
        File.write(File.join(dir, "lib/rspec_lean/version.rb"), "module RSpecLean\n  VERSION = '0.0.1'\nend\n")

        _, err, status = Open3.capture3(RbConfig.ruby, "-e", "load ARGV[0]", File.join(dir, version_file))
        expect(status).not_to be_success
        expect(err).to include("Could not read VERSION from #{File.join(dir, 'lib/rspec_lean/version.rb')}")
      end
    end
  end
end
