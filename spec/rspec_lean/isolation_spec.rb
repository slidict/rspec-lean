# frozen_string_literal: true

require "open3"
require "rbconfig"

RSpec.describe "RSpecLean isolation" do
  it "loads the shared API without defining RSpec::Core or Minitest" do
    root = File.expand_path("../..", __dir__)
    script = <<~RUBY
      require "rspec_lean"
      abort("Prism loaded") if defined?(Prism)
      abort("RSpec::Core loaded") if defined?(RSpec::Core)
      abort("Minitest loaded") if defined?(Minitest)
      puts RSpecLean::Result::STATUSES.join(",")
    RUBY

    clean_env = ENV.slice("PATH", "HOME", "TMPDIR", "GEM_HOME", "GEM_PATH")
    stdout, stderr, status = Open3.capture3(
      clean_env, RbConfig.ruby, "-Ilib", "-e", script,
      unsetenv_others: true, chdir: root
    )

    expect(status.success?).to be(true), "stderr: #{stderr}"
    expect(stdout.strip).to eq("proved,unproved,counterexample,unsupported,error")
  end
end

RSpec.describe "Adapter loading" do
  {
    "rspec/lean" => ["RSpec::Core", "Minitest", "rspec_lean/adapters/minitest"],
    "minitest/lean" => ["Minitest", "RSpec::Core", "rspec_lean/adapters/rspec"]
  }.each do |feature, (loaded, absent, other_adapter)|
    it "loads only #{loaded} and its adapter for #{feature}" do
      root = File.expand_path("../..", __dir__)
      script = <<~RUBY
        require #{feature.dump}
        abort("#{loaded} missing") unless defined?(#{loaded})
        abort("#{absent} loaded") if defined?(#{absent})
        abort("other adapter loaded") if $LOADED_FEATURES.any? { |file| file.end_with?("#{other_adapter}.rb") }
        puts RSpecLean::VERSION
      RUBY
      repo_lib = File.join(root, "lib")
      flags = [repo_lib, *$LOAD_PATH.reject { |path| path == repo_lib }].map { |path| "-I#{path}" }
      env = ENV.slice("PATH", "HOME", "TMPDIR", "GEM_HOME", "GEM_PATH")
      stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, *flags, "-e", script, unsetenv_others: true)

      expect(status).to be_success, stderr
      expect(stdout.strip).to eq(RSpecLean::VERSION)
    end
  end
end
