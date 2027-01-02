# frozen_string_literal: true

require "rspec/lean"
require_relative "../calculations"

RSpec.describe Calculations do
  prove :page_count, total: Integer, per_page: Integer do |total, per_page|
    if total >= 0 && per_page > 0
      pages = subject.page_count(total, per_page)
      expect(pages).to be >= 0
      expect(pages * per_page).to be >= total
      expect((pages - 1) * per_page).to be < total if total.positive?
      expect(pages.zero?).to eq(true) if total.zero?
    end
  end

  prove :split_share, total: Integer, people: Integer do |total, people|
    if total >= 0 && people > 0
      share = subject.split_share(total, people)
      remainder = total.modulo(people)
      expect(share).to be >= 0
      expect(share * people + remainder).to eq(total)
      expect(remainder.between?(0, people - 1)).to eq(true)
    end
  end

  prove :apply_discount, price: Integer do |price|
    if price >= 0
      result = subject.apply_discount(price)
      expect(result.between?(0, price)).to eq(true)
      expect(result).to eq(0) if price.zero?
    end
  end

  prove :clamp_percentage, value: Integer do |value|
    result = subject.clamp_percentage(value)
    expect(result.between?(Calculations::MIN_PERCENT, Calculations::MAX_PERCENT)).to eq(true)
    expect(result).to eq(value) if value.between?(Calculations::MIN_PERCENT, Calculations::MAX_PERCENT)
    expect(result).to eq(Calculations::MIN_PERCENT) if value < Calculations::MIN_PERCENT
    expect(result).to eq(Calculations::MAX_PERCENT) if value > Calculations::MAX_PERCENT
  end

  prove :round_up_minutes, minutes: Integer do |minutes|
    if minutes >= 0
      rounded = subject.round_up_minutes(minutes)
      expect(rounded).to be >= minutes
      expect(rounded).to be < minutes + Calculations::SLOT_MINUTES
      expect((rounded % Calculations::SLOT_MINUTES).zero?).to eq(true)
    end
  end

  prove :retry_delay, attempt: Integer do |attempt|
    delay = subject.retry_delay(attempt)
    expect(delay.between?(Calculations::BASE_RETRY_SECONDS, Calculations::MAX_RETRY_SECONDS)).to eq(true)
    expect(delay).to be <= attempt * Calculations::BASE_RETRY_SECONDS if attempt.positive?
  end

  prove :remaining_stock, stock: Integer, requested: Integer do |stock, requested|
    if stock >= 0 && requested >= 0
      left = subject.remaining_stock(stock, requested)
      expect(!left.negative?).to eq(true)
      expect(left).to be <= stock
      expect(left).to eq(stock - requested) if stock >= requested
    end
  end

  prove :align_even, count: Integer do |count|
    aligned = subject.align_even(count)
    expect(aligned.even?).to eq(true)
    expect(!aligned.odd?).to eq(true)
    expect(aligned.between?(count, count + 1)).to eq(true)
  end

  prove :balance_label, amount: Integer do |amount|
    expect(subject.balance_label(amount)).to eq(Calculations::LABEL_DEBIT) if amount.negative?
    expect(subject.balance_label(amount)).to eq(Calculations::LABEL_SETTLED) if amount.zero?
    expect(subject.balance_label(amount)).to eq(Calculations::LABEL_CREDIT) if amount.positive?
  end

  prove :normalize_hour, hour: Integer do |hour|
    normalized = subject.normalize_hour(hour)
    expect(normalized.between?(0, Calculations::HOURS_PER_DAY - 1)).to eq(true)
    expect(normalized).to eq(hour) if hour.between?(0, Calculations::HOURS_PER_DAY - 1)
    expect(subject.normalize_hour(hour + Calculations::HOURS_PER_DAY)).to eq(normalized)
  end
end
