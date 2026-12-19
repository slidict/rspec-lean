# frozen_string_literal: true

require "fileutils"
require "rubygems/package"
require "stringio"
require "tmpdir"

# Builds each gem as `gem build` does and inspects the .gem file itself.
module BuiltGems
  ROOT = File.expand_path("..", __dir__)
  ADAPTERS = {
    "rspec-lean" => { own: "rspec", other: "minitest", framework: "rspec-core" },
    "minitest-lean" => { own: "minitest", other: "rspec", framework: "minitest" }
  }.freeze

  module_function

  def package(name)
    @packages ||= {}
    @packages[name] ||= build(name)
  end

  # Directories of the built gems, removed when the suite ends.
  def directories = (@directories ||= [])

  def cleanup
    directories.each { |dir| FileUtils.remove_entry(dir, true) }
    directories.clear
  end

  def build(name)
    dir = Dir.mktmpdir
    directories << dir
    path = File.join(dir, "#{name}.gem")
    Dir.chdir(ROOT) do
      spec = Gem::Specification.load("#{name}.gemspec")
      quietly { Gem::Package.build(spec, false, false, path) }
    end
    Gem::Package.new(path)
  end

  # Gem::Package.build prints its own warnings and messages.
  def quietly
    out = $stdout
    err = $stderr
    $stdout = StringIO.new
    $stderr = StringIO.new
    yield
  ensure
    $stdout = out
    $stderr = err
  end
end

RSpec.configure { |config| config.after(:suite) { BuiltGems.cleanup } }

RSpec.describe "Built gems" do
  BuiltGems::ADAPTERS.each do |name, adapter|
    context name do
      let(:package) { BuiltGems.package(name) }
      let(:files) { package.contents }

      it "ships only library code, the license, the README and the pinned toolchain" do
        expect(files.reject { |file| file.start_with?("lib/") })
          .to contain_exactly("LICENSE", "README.md", "lean-toolchain")
        expect(files).to all(satisfy { |file| !file.start_with?("lib/") || file.end_with?(".rb") })
      end

      it "ships its own adapter and the shared engine, never the other adapter" do
        expect(files).to include("lib/#{adapter[:own]}/lean.rb", "lib/#{adapter[:own]}/lean/version.rb",
                                 "lib/rspec_lean/adapters/#{adapter[:own]}.rb", "lib/rspec_lean.rb",
                                 "lib/rspec_lean/version.rb", "lib/rspec_lean/verifier.rb")
        expect(files.grep(%r{\Alib/#{adapter[:other]}/|adapters/#{adapter[:other]}\.rb\z})).to be_empty
      end

      it "depends only on its own framework and prism" do
        dependencies = package.spec.runtime_dependencies.map(&:name)
        expect(dependencies).to contain_exactly(adapter[:framework], "prism")
      end

      it "has the version of the single version source" do
        expect(package.spec.version.to_s).to eq(RSpecLean::VERSION)
      end
    end
  end
end

RSpec.describe "Single version source" do
  let(:root) { BuiltGems::ROOT }

  it "keeps the only version literal in lib/rspec_lean/version.rb" do
    literals = Dir["lib/**/*.rb", "*.gemspec", base: root].select do |file|
      File.read(File.join(root, file)).match?(/VERSION = "\d/)
    end
    expect(literals).to eq(["lib/rspec_lean/version.rb"])
  end

  it "gives both adapters the engine's version" do
    require "minitest/lean/version"
    expect([RSpec::Lean::VERSION, Minitest::Lean::VERSION]).to all(eq(RSpecLean::VERSION))
  end
end

RSpec.describe "Lean build artifacts" do
  it "ignores the .lake directory in Git checkouts" do
    expect(File.readlines(File.join(BuiltGems::ROOT, ".gitignore"), chomp: true)).to include(".lake/")
  end
end
