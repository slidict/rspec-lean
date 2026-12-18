# frozen_string_literal: true

# Acceptance fixture; keep within the supported Ruby subset.
class Calculator
  # rubocop:disable Naming/MethodParameterName, Style/MinMaxComparison
  def add(a, b) = a + b
  def increment(a) = a + 1
  def max(a, b) = a >= b ? a : b
  def absolute(a) = a < 0 ? -a : a
  # rubocop:enable Naming/MethodParameterName, Style/MinMaxComparison
end
