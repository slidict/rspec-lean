# frozen_string_literal: true

require "minitest/autorun"
require "minitest/lean"

class MinitestLeanTest < Minitest::Test
  def test_version
    assert_match(/\A\d+\.\d+\.\d+\z/, Minitest::Lean::VERSION)
  end

  def test_error
    assert_operator Minitest::Lean::Error, :<, StandardError
  end
end
