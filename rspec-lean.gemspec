# frozen_string_literal: true

require_relative "lib/rspec/lean/version"

Gem::Specification.new do |spec|
  spec.name = "rspec-lean"
  spec.version = RSpec::Lean::VERSION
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

  # Package only files tracked by git, without development files.
  gemspec = File.basename(__FILE__)
  spec.files = IO.popen(%w[git ls-files -z], chdir: __dir__, err: IO::NULL) do |ls|
    ls.readlines("\x0", chomp: true).reject do |f|
      (f == gemspec) || (f == "minitest-lean.gemspec") ||
        f.start_with?(*%w[bin/ Gemfile .gitignore .rspec lib/minitest/ spec/ test/ scripts/ .github/])
    end
  end
  spec.require_paths = ["lib"]
end
