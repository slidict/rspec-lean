# frozen_string_literal: true

source "https://rubygems.org"

gemspec name: "rspec-lean"
gemspec name: "minitest-lean"

group :development, :test do
  gem "minitest", ">= 5.0", "< 7"
  gem "rake", "~> 13.0"
  gem "rspec", "~> 3.0"
end

# Lint and coverage tools are optional so CI and the release job do not install them.
# Enable them with `bundle config set --local with tools`; the dev container sets BUNDLE_WITH.
group :tools, optional: true do
  # RuboCop depends on parallel; 2.x requires Ruby 3.3, and the gems support Ruby 3.2.
  gem "parallel", "< 2"
  gem "rubocop", "~> 1.0"
  gem "simplecov", "~> 0.22"
end
