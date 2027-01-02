# frozen_string_literal: true

class Calculations
  DISCOUNT_PERCENT = 15
  PERCENT_BASE = 100
  MIN_PERCENT = 0
  MAX_PERCENT = 100
  SLOT_MINUTES = 15
  BASE_RETRY_SECONDS = 5
  MAX_RETRY_SECONDS = 60
  HOURS_PER_DAY = 24
  LABEL_DEBIT = "debit"
  LABEL_SETTLED = "settled"
  LABEL_CREDIT = "credit"

  # 1. Pagination: number of pages needed for `total` items.
  def page_count(total, per_page)
    return 0 if total.zero?

    (total + per_page - 1) / per_page
  end

  # 2. Bill splitting: equal whole share per person.
  def split_share(total, people)
    total.div(people)
  end

  # 3. Percentage discount using integer constants.
  def apply_discount(price)
    price - (price * DISCOUNT_PERCENT) / PERCENT_BASE
  end

  # 4. Range clamping to [0, 100].
  def clamp_percentage(value)
    value.clamp(MIN_PERCENT, MAX_PERCENT)
  end

  # 5. Time rounding up to the next 15-minute slot.
  def round_up_minutes(minutes)
    ((minutes + SLOT_MINUTES - 1) / SLOT_MINUTES) * SLOT_MINUTES
  end

  # 6. Retry backoff seconds bounded between base and maximum delay.
  def retry_delay(attempt)
    raw = [attempt, 1].max * BASE_RETRY_SECONDS
    [raw, MAX_RETRY_SECONDS].min
  end

  # 7. Remaining stock after a request, never dropping below zero.
  def remaining_stock(stock, requested)
    [stock - requested, 0].max
  end

  # 8. Align a count up to the nearest even integer.
  def align_even(count)
    count.even? ? count : count + 1
  end

  # 9. Classify a signed balance using string constants.
  def balance_label(amount)
    if amount.negative?
      LABEL_DEBIT
    elsif amount.zero?
      LABEL_SETTLED
    else
      LABEL_CREDIT
    end
  end

  # 10. Wrap an hour offset into 0..23 using floor modulo.
  def normalize_hour(hour)
    hour % HOURS_PER_DAY
  end
end
