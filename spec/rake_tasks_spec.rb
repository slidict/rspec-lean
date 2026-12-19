# frozen_string_literal: true

require "rake"

# Bundler's release task and its subtasks would tag, push and publish from a
# local checkout. The Rakefile replaces each with one that refuses.
RSpec.shared_context "with the Rakefile loaded" do
  around do |example|
    previous = [Rake.application, Rake::TaskManager.record_task_metadata]
    Rake.application = Rake::Application.new
    Rake::TaskManager.record_task_metadata = true # keep desc, as rake -T does
    load File.expand_path("../Rakefile", __dir__)
    example.run
  ensure
    Rake.application, Rake::TaskManager.record_task_metadata = previous
  end
end

RSpec.describe "Rakefile release tasks" do
  include_context "with the Rakefile loaded"

  tasks = %w[rspec_lean minitest_lean].product(%w[release release:guard_clean release:source_control_push
                                                  release:rubygem_push]).map { |scope, task| "#{scope}:#{task}" }

  it "refuses every task under each release namespace, whatever Bundler names them" do
    names = Rake::Task.tasks.map(&:name).grep(/\A(?:rspec_lean|minitest_lean):release(?::|\z)/)
    expect(names).to include(*tasks)
    expect(names.map { |name| Rake::Task[name].comment }).to all(start_with("Refuse: "))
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
