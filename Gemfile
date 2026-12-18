# frozen_string_literal: true

source "https://rubygems.org"

gemspec name: "rspec-lean"
gemspec name: "minitest-lean"

group :development, :test do
  gem "minitest", "~> 5.0"
  # RuboCop depends on parallel; 2.x requires Ruby 3.3, and CI still tests Ruby 3.2.
  gem "parallel", "< 2"
  gem "rake", "~> 13.0"
  gem "rspec", "~> 3.0"
  gem "rubocop", "~> 1.0"
  gem "simplecov", "~> 0.22"
end
