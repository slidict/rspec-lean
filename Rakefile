# frozen_string_literal: true

require "bundler/gem_helper"
require "rake/testtask"
require "rspec/core/rake_task"

# Bundler's gem tasks for each gem, under its own namespace:
# rspec_lean:build, minitest_lean:build, and so on. Both build into pkg/.
{ rspec_lean: "rspec-lean", minitest_lean: "minitest-lean" }.each do |scope, name|
  namespace(scope) do
    Bundler::GemHelper.install_tasks(name:)
    # Bundler's release task tags and pushes from this machine. Publishing goes
    # only through the Release workflow, so the task refuses instead.
    Rake::Task["#{scope}:release"].clear
    desc "Refuse: #{name} is released by the Release workflow"
    task(:release) { abort "Release #{name} with the Release workflow on main, not from a local checkout." }
  end
end

desc "Build rspec-lean and minitest-lean into pkg/"
task build: %w[rspec_lean:build minitest_lean:build]

RSpec::Core::RakeTask.new(:spec)
Rake::TestTask.new(:test) do |task|
  task.pattern = "test/**/*_test.rb"
end

task default: %i[spec test]
