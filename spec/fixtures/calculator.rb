# frozen_string_literal: true

# Preserve the example signatures and conditional from the API design.
# rubocop:disable-next Naming/MethodParameterName, Style/MinMaxComparison
class Calculator
  def add(a, b) = a + b
  def increment(a) = a + 1
  def max(a, b) = a >= b ? a : b
  def absolute(a) = a < 0 ? -a : a

  def distance(a, b)
    if a >= b
      a - b
    else
      b - a
    end
  end
end
