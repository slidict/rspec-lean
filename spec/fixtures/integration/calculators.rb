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
