# frozen_string_literal: true

class Calculator
  def add(a, b)
    a + b
  end

  def increment(a)
    a + 1
  end

  def max(a, b)
    if a >= b
      a
    else
      b
    end
  end

  def distance(a, b)
    if a >= b
      a - b
    else
      b - a
    end
  end

  def absolute(a)
    if a < 0
      -a
    else
      a
    end
  end
end
