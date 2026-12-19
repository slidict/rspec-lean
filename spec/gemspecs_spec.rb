# frozen_string_literal: true

RSpec.describe "Gemspec dependencies" do
  let(:root) { File.expand_path("..", __dir__) }
  let(:rspec_spec) { Gem::Specification.load(File.join(root, "rspec-lean.gemspec")) }
  let(:minitest_spec) { Gem::Specification.load(File.join(root, "minitest-lean.gemspec")) }

  it "declares prism and rspec-core runtime dependencies for rspec-lean" do
    deps = rspec_spec.runtime_dependencies.to_h { |dep| [dep.name, dep.requirement] }

    expect(deps.keys).to contain_exactly("prism", "rspec-core")
    expect(deps["rspec-core"]).to eq(Gem::Requirement.new("~> 3.0"))
    expect(deps["prism"]).to eq(Gem::Requirement.new(">= 0.19", "< 2"))
    expect(deps).not_to have_key("minitest")
  end

  it "declares prism and minitest runtime dependencies for minitest-lean" do
    deps = minitest_spec.runtime_dependencies.to_h { |dep| [dep.name, dep.requirement] }

    expect(deps.keys).to contain_exactly("prism", "minitest")
    expect(deps["minitest"]).to eq(Gem::Requirement.new(">= 5.0", "< 7"))
    expect(deps["prism"]).to eq(Gem::Requirement.new(">= 0.19", "< 2"))
    expect(deps).not_to have_key("rspec")
    expect(deps).not_to have_key("rspec-core")
  end
end

RSpec.describe "Gemspec files" do
  let(:root) { File.expand_path("..", __dir__) }
  let(:rspec_files) { Gem::Specification.load(File.join(root, "rspec-lean.gemspec")).files }
  let(:minitest_files) { Gem::Specification.load(File.join(root, "minitest-lean.gemspec")).files }
  let(:shared_files) { ["lib/rspec_lean.rb"] + Dir["lib/rspec_lean/**/*.rb", base: root].grep_v(%r{/adapters/}) }

  it "packages the pinned Lean toolchain the prover reads in both gems" do
    expect([rspec_files, minitest_files]).to all(include("lean-toolchain"))
  end

  it "packages shared code in rspec-lean and excludes minitest adapter" do
    expect(rspec_files).to include(*shared_files, "lib/rspec/lean.rb", "lib/rspec_lean/adapters/rspec.rb")
    expect(rspec_files.none? { |file| file.start_with?("lib/minitest/") }).to be(true)
    expect(rspec_files).not_to include("lib/rspec_lean/adapters/minitest.rb")
  end

  it "packages shared code in minitest-lean and excludes rspec adapter" do
    expect(minitest_files).to include(*shared_files, "lib/minitest/lean.rb", "lib/rspec_lean/adapters/minitest.rb")
    expect(minitest_files.none? { |file| file.start_with?("lib/rspec/") }).to be(true)
    expect(minitest_files).not_to include("lib/rspec_lean/adapters/rspec.rb")
  end
end
