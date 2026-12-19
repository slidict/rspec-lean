# frozen_string_literal: true

require "fileutils"
require "open3"
require "tmpdir"

RSpec.describe "scripts/check-installed-gems.sh" do
  let(:root) { File.expand_path("../..", __dir__) }
  let(:script) { "scripts/check-installed-gems.sh" }

  it "rejects an unknown gem name with usage" do
    _, err, status = Open3.capture3("sh", File.join(root, script), "unknown")
    expect(status.exitstatus).to eq(2)
    expect(err).to include("Usage:", "rspec-lean|minitest-lean")
  end

  it "reports a missing built gem before attempting an install" do
    Dir.mktmpdir do |dir|
      version = "lib/rspec_lean/version.rb"
      [script, version].each do |file|
        FileUtils.mkdir_p(File.join(dir, File.dirname(file)))
        FileUtils.cp(File.join(root, file), File.join(dir, file))
      end

      _, err, status = Open3.capture3("sh", File.join(dir, script), "rspec-lean")
      expect(status).not_to be_success
      expect(err).to include("missing pkg/rspec-lean-#{RSpecLean::VERSION}.gem", "bundle exec rake build")
    end
  end
end
