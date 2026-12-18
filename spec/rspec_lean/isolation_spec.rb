# frozen_string_literal: true

require "open3"
require "rbconfig"

RSpec.describe "RSpecLean isolation" do
  it "loads the shared API without defining RSpec::Core or Minitest" do
    root = File.expand_path("../..", __dir__)
    script = <<~RUBY
      require "rspec_lean"
      abort("RSpec::Core loaded") if defined?(RSpec::Core)
      abort("Minitest loaded") if defined?(Minitest)
      puts RSpecLean::Result::STATUSES.join(",")
    RUBY

    stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-Ilib", "-e", script, chdir: root)

    expect(status.success?).to be(true), "stderr: #{stderr}"
    expect(stdout.strip).to eq("proved,unproved,counterexample,unsupported,error")
  end
end
