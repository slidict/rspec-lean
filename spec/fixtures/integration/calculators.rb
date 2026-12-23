# frozen_string_literal: true

# Methods the integration tests verify with real Lean. Keep them in one file the
# verifier reads as source.
# rubocop:disable Naming/MethodParameterName

# Correct: distance is (a - b).abs for every pair of integers.
class IntegrationCalculator
  def distance(a, b)
    if a >= b
      a - b
    else
      b - a
    end
  end
end

# Off by one: increment returns a + 2.
class OffByOneCalculator
  def increment(a) = a + 2
end

# Right on the 16 representative pairs, wrong at (1_000_000, 0).
class TrappedDistance
  def distance(a, b)
    if a == 1_000_000 && b == 0
      0
    elsif a >= b
      a - b
    else
      b - a
    end
  end
end

# The same trap written with an early return.
class EarlyReturnDistance
  def distance(a, b)
    return 0 if a == 1_000_000 && b == 0

    a >= b ? a - b : b - a
  end
end

# Pure class methods (def self.m and class << self) with required keyword arguments.
class ClassMethodCalculator
  def self.shift(base, delta:)
    base + delta
  end

  class << self
    def difference(minuend:, subtrahend:)
      minuend - subtrahend
    end
  end
end

# Pure module_function with a required keyword argument.
module ModuleFunctionCalculator
  module_function

  def clamp_nonneg(value:)
    value < 0 ? 0 : value # rubocop:disable Style/MinMaxComparison
  end
end

# Used to verify that a wrong expectation on a keyword class method fails proof.
class WrongKeywordCalculator
  def self.difference(minuend:, subtrahend:)
    minuend - subtrahend
  end
end
# rubocop:enable Naming/MethodParameterName

# rubocop:disable Naming/MethodParameterName

# Arrays of Integers. Correct: map keeps the length and doubles the sum.
class IntegrationList
  def doubled(xs) = xs.map { |x| x * 2 }
end

# Triples instead of doubling.
class TripledList
  def doubled(xs) = xs.map { |x| x * 3 }
end

# Right for every non-empty array. Wrong only for the empty one.
class EmptyTrapList
  def total(xs) = xs.empty? ? 1 : xs.sum
end

# Mutates its argument, which is outside the supported subset.
class DestructiveList
  def doubled(xs) = xs.map! { |x| x * 2 }
end
# rubocop:enable Naming/MethodParameterName

class Label
  def format(text, enabled)
    return nil unless enabled
    return "" if text == ""

    "★#{text}"
  end

  def visible(text, enabled)
    enabled && text != ""
  end

  def position(enabled)
    unless enabled
      return()
    else
      1
    end
  end

  def flag(enabled)
    return false if enabled

    nil
  end
end
