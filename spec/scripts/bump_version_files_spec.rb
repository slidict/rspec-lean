# frozen_string_literal: true

require_relative "../support/release_scripts"

RSpec.describe "scripts/bump-version-files.sh" do
  include ReleaseScriptHelpers

  it "moves the single version source and both lockfile entries" do
    Dir.mktmpdir do |dir|
      stage_bump(dir)
      _, err, status = ReleaseScripts.run("bump-version-files.sh", RSpecLean::VERSION, "9.8.7", chdir: dir)
      expect(status).to be_success, err

      lock = File.read(File.join(dir, "Gemfile.lock"))
      expect(lock.scan(/^ +(rspec-lean|minitest-lean) \(([^)]+)\)$/).uniq)
        .to contain_exactly(%w[rspec-lean 9.8.7], %w[minitest-lean 9.8.7])
      expect(%w[rspec minitest].map { |adapter| adapter_version(dir, adapter) }).to eq(%w[9.8.7 9.8.7])
    end
  end

  it "fails when the version source does not hold the current version" do
    Dir.mktmpdir do |dir|
      stage_bump(dir)
      _, err, status = ReleaseScripts.run("bump-version-files.sh", "7.7.7", "9.8.7", chdir: dir)
      expect(status).not_to be_success
      expect(err).to include("::error::")
    end
  end
end
