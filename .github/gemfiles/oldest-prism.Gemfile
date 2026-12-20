# frozen_string_literal: true

source "https://rubygems.org"

gemspec name: "rspec-lean", path: "../.."
gemspec name: "minitest-lean", path: "../.."

gem "prism", "0.19.0"

group :development, :test do
  # Minitest 6 requires Prism 1.5 or later.
  gem "minitest", ">= 5.0", "< 6"
  gem "rake", "~> 13.0"
  gem "rspec", "~> 3.0"
end
