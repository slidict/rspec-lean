# frozen_string_literal: true

require "minitest/autorun"
require "minitest/lean"
require_relative "../calculations"

class CalculationsProofTest < Minitest::Test
  def test_page_count
    assert_proof Calculations, :page_count, total: Integer, per_page: Integer do |total, per_page|
      if total >= 0 && per_page > 0
        pages = Calculations.new.page_count(total, per_page)
        assert_operator pages, :>=, 0
        assert_operator pages * per_page, :>=, total
        assert_operator (pages - 1) * per_page, :<, total if total.positive?
        assert pages.zero? if total.zero?
      end
    end
  end

  def test_split_share
    assert_proof Calculations, :split_share, total: Integer, people: Integer do |total, people|
      if total >= 0 && people > 0
        share = Calculations.new.split_share(total, people)
        remainder = total.modulo(people)
        assert_operator share, :>=, 0
        assert_equal total, share * people + remainder
        assert remainder.between?(0, people - 1)
      end
    end
  end

  def test_apply_discount
    assert_proof Calculations, :apply_discount, price: Integer do |price|
      if price >= 0
        result = Calculations.new.apply_discount(price)
        assert result.between?(0, price)
        assert_equal 0, result if price.zero?
      end
    end
  end

  def test_clamp_percentage
    assert_proof Calculations, :clamp_percentage, value: Integer do |value|
      result = Calculations.new.clamp_percentage(value)
      assert result.between?(Calculations::MIN_PERCENT, Calculations::MAX_PERCENT)
      assert_equal value, result if value.between?(Calculations::MIN_PERCENT, Calculations::MAX_PERCENT)
      assert_equal Calculations::MIN_PERCENT, result if value < Calculations::MIN_PERCENT
      assert_equal Calculations::MAX_PERCENT, result if value > Calculations::MAX_PERCENT
    end
  end

  def test_round_up_minutes
    assert_proof Calculations, :round_up_minutes, minutes: Integer do |minutes|
      if minutes >= 0
        rounded = Calculations.new.round_up_minutes(minutes)
        assert_operator rounded, :>=, minutes
        assert_operator rounded, :<, minutes + Calculations::SLOT_MINUTES
        assert (rounded % Calculations::SLOT_MINUTES).zero?
      end
    end
  end

  def test_retry_delay
    assert_proof Calculations, :retry_delay, attempt: Integer do |attempt|
      delay = Calculations.new.retry_delay(attempt)
      assert delay.between?(Calculations::BASE_RETRY_SECONDS, Calculations::MAX_RETRY_SECONDS)
      assert_operator delay, :<=, attempt * Calculations::BASE_RETRY_SECONDS if attempt.positive?
    end
  end

  def test_remaining_stock
    assert_proof Calculations, :remaining_stock, stock: Integer, requested: Integer do |stock, requested|
      if stock >= 0 && requested >= 0
        left = Calculations.new.remaining_stock(stock, requested)
        assert !left.negative?
        assert_operator left, :<=, stock
        assert_equal stock - requested, left if stock >= requested
      end
    end
  end

  def test_align_even
    assert_proof Calculations, :align_even, count: Integer do |count|
      aligned = Calculations.new.align_even(count)
      assert aligned.even?
      assert !aligned.odd?
      assert aligned.between?(count, count + 1)
    end
  end

  def test_balance_label
    assert_proof Calculations, :balance_label, amount: Integer do |amount|
      assert_equal Calculations::LABEL_DEBIT, Calculations.new.balance_label(amount) if amount.negative?
      assert_equal Calculations::LABEL_SETTLED, Calculations.new.balance_label(amount) if amount.zero?
      assert_equal Calculations::LABEL_CREDIT, Calculations.new.balance_label(amount) if amount.positive?
    end
  end

  def test_normalize_hour
    assert_proof Calculations, :normalize_hour, hour: Integer do |hour|
      normalized = Calculations.new.normalize_hour(hour)
      assert normalized.between?(0, Calculations::HOURS_PER_DAY - 1)
      assert_equal hour, normalized if hour.between?(0, Calculations::HOURS_PER_DAY - 1)
      assert_equal normalized, Calculations.new.normalize_hour(hour + Calculations::HOURS_PER_DAY)
    end
  end
end
