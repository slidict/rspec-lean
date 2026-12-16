# frozen_string_literal: true

require "bundler/gem_helper"
require "rake/testtask"
require "rspec/core/rake_task"

Bundler::GemHelper.install_tasks(name: "rspec-lean")

RSpec::Core::RakeTask.new(:spec)
Rake::TestTask.new(:test) do |task|
  task.pattern = "test/**/*_test.rb"
end

task default: %i[spec test]
