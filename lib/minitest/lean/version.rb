# frozen_string_literal: true

module Minitest
  module Lean
    # The version of the engine shipped in this gem, read from this gem's own copy
    # of lib/rspec_lean/version.rb. It is read rather than required, so an engine
    # loaded first from another gem keeps its own version and the version check in
    # minitest/lean.rb can tell the two apart.
    VERSION = File.read(File.expand_path("../../rspec_lean/version.rb", __dir__))[/VERSION = "([^"]+)"/, 1]&.freeze ||
              raise("Could not read VERSION from #{File.expand_path('../../rspec_lean/version.rb', __dir__)}")
  end
end
