# frozen_string_literal: true

require_relative "lib/rspec_lean/version"

Gem::Specification.new do |spec|
  spec.name = "rspec-lean"
  spec.version = RSpecLean::VERSION
  spec.authors = ["slidict"]

  spec.summary = "Aims to bring formal verification of Ruby methods with Lean 4 to RSpec."
  spec.description = "rspec-lean aims to let you formally verify Ruby methods with Lean 4 from RSpec. " \
                     "It is in early development and has no usable features yet."
  spec.homepage = "https://github.com/slidict/rspec-lean"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["rubygems_mfa_required"] = "true"

  # List the packaged files explicitly, like minitest-lean, so development files never
  # ship and the list does not depend on git being usable where the gem is built.
  spec.files = Dir["lib/**/*.rb", base: __dir__].reject do |file|
    file.start_with?("lib/minitest/") || file == "lib/rspec_lean/adapters/minitest.rb"
  end + %w[LICENSE README.md lean-toolchain]
  spec.require_paths = ["lib"]

  spec.add_dependency "prism", ">= 0.19", "< 3"
  spec.add_dependency "rspec-core", "~> 3.0"
end
