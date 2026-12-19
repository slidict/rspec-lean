# frozen_string_literal: true

require "rake"

# Bundler's release task and its subtasks would tag, push and publish from a
# local checkout. The Rakefile replaces each with one that refuses.
RSpec.describe "Rakefile release tasks" do
  rakefile = File.expand_path("../Rakefile", __dir__)
  tasks = %w[rspec_lean minitest_lean].product(%w[release release:guard_clean release:source_control_push
                                                  release:rubygem_push]).map { |scope, task| "#{scope}:#{task}" }

  around do |example|
    previous = [Rake.application, Rake::TaskManager.record_task_metadata]
    Rake.application = Rake::Application.new
    Rake::TaskManager.record_task_metadata = true # keep desc, as rake -T does
    load rakefile
    example.run
  ensure
    Rake.application, Rake::TaskManager.record_task_metadata = previous
  end

  tasks.each do |name|
    it "#{name} refuses and points at the Release workflow" do
      task = Rake::Task[name]
      gem = name.start_with?("rspec_lean") ? "rspec-lean" : "minitest-lean"
      expect(task.prerequisites).to be_empty
      expect(task.comment).to eq("Refuse: #{gem} is released by the Release workflow")
      expect { expect { task.invoke }.to raise_error(SystemExit) }
        .to output(/Release #{gem} with the Release workflow on main/).to_stderr
    end
  end
end
