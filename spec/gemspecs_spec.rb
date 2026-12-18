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
