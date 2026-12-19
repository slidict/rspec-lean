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
      expect(lockfile_entries(lock))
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

RSpec.describe "scripts/bump-version-files.sh with CRLF files" do
  include ReleaseScriptHelpers

  it "moves CRLF files (a Windows checkout with core.autocrlf) and keeps their line endings" do
    Dir.mktmpdir do |dir|
      stage_bump(dir)
      files = %w[lib/rspec_lean/version.rb Gemfile.lock].map { |file| File.join(dir, file) }
      files.each { |file| File.binwrite(file, File.binread(file).gsub(/\r?\n/, "\r\n")) }
      _, err, status = ReleaseScripts.run("bump-version-files.sh", RSpecLean::VERSION, "9.8.7", chdir: dir)
      expect(status).to be_success, err

      lock = File.binread(files.last)
      expect(lockfile_entries(lock)).to contain_exactly(%w[rspec-lean 9.8.7], %w[minitest-lean 9.8.7])
      expect(files.map { |file| File.binread(file).scan(/(?<!\r)\n/) }).to all(be_empty)
      expect(%w[rspec minitest].map { |adapter| adapter_version(dir, adapter) }).to eq(%w[9.8.7 9.8.7])
    end
  end
end

RSpec.describe "scripts/bump-version-files.sh with unusual files" do
  include ReleaseScriptHelpers

  it "succeeds when Gemfile.lock is far larger than a pipe buffer" do
    Dir.mktmpdir do |dir|
      stage_bump(dir)
      File.write(File.join(dir, "Gemfile.lock"), "# #{'x' * 100}\n" * 5_000, mode: "a")
      _, err, status = ReleaseScripts.run("bump-version-files.sh", RSpecLean::VERSION, "9.8.7", chdir: dir)
      expect(status).to be_success, err
    end
  end

  it "leaves no backup files from sed behind" do
    Dir.mktmpdir do |dir|
      stage_bump(dir)
      ReleaseScripts.run("bump-version-files.sh", RSpecLean::VERSION, "9.8.7", chdir: dir)
      expect(Dir.glob("**/*.bak", base: dir)).to be_empty
    end
  end
end
