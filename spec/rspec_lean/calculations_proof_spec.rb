# frozen_string_literal: true

# rubocop:disable Metrics/BlockLength

require "spec_helper"
require "tempfile"
require_relative "../support/lean_toolchain"
require_relative "../../examples/calculations"

# Intentionally buggy counterparts for each of the 10 common calculations,
# plus methods testing division-by-zero, invalid clamp bounds, and negative divisors.
class BuggyCalculations
  DISCOUNT_PERCENT = Calculations::DISCOUNT_PERCENT
  PERCENT_BASE = Calculations::PERCENT_BASE
  MIN_PERCENT = Calculations::MIN_PERCENT
  MAX_PERCENT = Calculations::MAX_PERCENT
  SLOT_MINUTES = Calculations::SLOT_MINUTES
  BASE_RETRY_SECONDS = Calculations::BASE_RETRY_SECONDS
  MAX_RETRY_SECONDS = Calculations::MAX_RETRY_SECONDS
  HOURS_PER_DAY = Calculations::HOURS_PER_DAY
  LABEL_DEBIT = Calculations::LABEL_DEBIT
  LABEL_SETTLED = Calculations::LABEL_SETTLED
  LABEL_CREDIT = Calculations::LABEL_CREDIT

  # 1. Off-by-one: forgets ceiling.
  def page_count(total, per_page)
    return 0 if total.zero?

    total / per_page
  end

  # 2. Wrong share: adds 1 before dividing.
  def split_share(total, people)
    (total + 1).div(people)
  end

  # 3. Wrong denominator: divides by 10 instead of 100.
  def apply_discount(price)
    price - (price * DISCOUNT_PERCENT) / 10
  end

  # 4. Missing lower bound.
  def clamp_percentage(value)
    [value, MAX_PERCENT].min
  end

  # 5. Rounds down instead of up.
  def round_up_minutes(minutes)
    (minutes / SLOT_MINUTES) * SLOT_MINUTES
  end

  # 6. Missing lower bound for non-positive attempts.
  def retry_delay(attempt)
    [attempt * BASE_RETRY_SECONDS, MAX_RETRY_SECONDS].min
  end

  # 7. Allows negative remaining stock.
  def remaining_stock(stock, requested)
    stock - requested
  end

  # 8. Swaps even? and odd?.
  def align_even(count)
    count.odd? ? count : count + 1
  end

  # 9. Misclassifies zero as debit.
  def balance_label(amount)
    amount <= 0 ? LABEL_DEBIT : LABEL_CREDIT
  end

  # 10. Uses abs before modulo, breaking negative wrap-around.
  def normalize_hour(hour)
    hour.abs % HOURS_PER_DAY
  end
end

class SafetyAndDivisorSamples
  def raw_div(dividend, divisor) = dividend / divisor
  def raw_mod(dividend, divisor) = dividend % divisor
  def raw_div_method(dividend, divisor) = dividend.div(divisor)
  def raw_modulo_method(dividend, divisor) = dividend.modulo(divisor)
  def bad_guard_div(dividend, divisor) = divisor >= 0 ? dividend / divisor : 0
  def safe_div(dividend, divisor) = divisor.zero? ? 0 : dividend / divisor
  def raw_clamp(val, low, high) = val.clamp(low, high)
  def inverted_clamp(val) = val.clamp(10, 5)
  def safe_clamp(val, low, high) = low <= high ? val.clamp(low, high) : val
end

RSpec.describe RSpecLean::Verifier, "10 common calculations and safety proofs", :lean do
  include LeanToolchain::Helpers

  before { require_lean! }

  def verify(klass, name, params, body, syntax: :rspec)
    decls = params.map { |k, t| "#{k}: #{t.name}" }.join(", ")
    prefix = syntax == :rspec ? "prove" : "assert_proof #{klass.name},"
    text = "#{prefix} :#{name}, #{decls} do |#{params.keys.join(', ')}|\n#{body}\nend\n"
    Tempfile.create do |file|
      file.write(text)
      file.flush
      spec = RSpecLean::Specification.new(klass, name, params, proc { raise }, syntax, [file.path, 1])
      described_class.new(prover: RSpecLean::Prover::Runner.new(timeout: 60)).call(spec)
    end
  end

  TEN_CALCULATIONS = {
    page_count: [{ total: Integer, per_page: Integer }, <<~SPEC],
      if total >= 0 && per_page > 0
        pages = subject.page_count(total, per_page)
        expect(pages).to be >= 0
        expect(pages * per_page).to be >= total
        expect((pages - 1) * per_page).to be < total if total.positive?
        expect(pages.zero?).to eq(true) if total.zero?
      end
    SPEC
    split_share: [{ total: Integer, people: Integer }, <<~SPEC],
      if total >= 0 && people > 0
        share = subject.split_share(total, people)
        remainder = total.modulo(people)
        expect(share).to be >= 0
        expect(share * people + remainder).to eq(total)
        expect(remainder.between?(0, people - 1)).to eq(true)
      end
    SPEC
    apply_discount: [{ price: Integer }, <<~SPEC],
      if price >= 0
        result = subject.apply_discount(price)
        expect(result.between?(0, price)).to eq(true)
        expect(result).to eq(0) if price.zero?
      end
    SPEC
    clamp_percentage: [{ value: Integer }, <<~SPEC],
      result = subject.clamp_percentage(value)
      expect(result.between?(Calculations::MIN_PERCENT, Calculations::MAX_PERCENT)).to eq(true)
      expect(result).to eq(value) if value.between?(Calculations::MIN_PERCENT, Calculations::MAX_PERCENT)
      expect(result).to eq(Calculations::MIN_PERCENT) if value < Calculations::MIN_PERCENT
      expect(result).to eq(Calculations::MAX_PERCENT) if value > Calculations::MAX_PERCENT
    SPEC
    round_up_minutes: [{ minutes: Integer }, <<~SPEC],
      if minutes >= 0
        rounded = subject.round_up_minutes(minutes)
        expect(rounded).to be >= minutes
        expect(rounded).to be < minutes + Calculations::SLOT_MINUTES
        expect((rounded % Calculations::SLOT_MINUTES).zero?).to eq(true)
      end
    SPEC
    retry_delay: [{ attempt: Integer }, <<~SPEC],
      delay = subject.retry_delay(attempt)
      expect(delay.between?(Calculations::BASE_RETRY_SECONDS, Calculations::MAX_RETRY_SECONDS)).to eq(true)
      expect(delay).to be <= attempt * Calculations::BASE_RETRY_SECONDS if attempt.positive?
    SPEC
    remaining_stock: [{ stock: Integer, requested: Integer }, <<~SPEC],
      if stock >= 0 && requested >= 0
        left = subject.remaining_stock(stock, requested)
        expect(!left.negative?).to eq(true)
        expect(left).to be <= stock
        expect(left).to eq(stock - requested) if stock >= requested
      end
    SPEC
    align_even: [{ count: Integer }, <<~SPEC],
      aligned = subject.align_even(count)
      expect(aligned.even?).to eq(true)
      expect(!aligned.odd?).to eq(true)
      expect(aligned.between?(count, count + 1)).to eq(true)
    SPEC
    balance_label: [{ amount: Integer }, <<~SPEC],
      expect(subject.balance_label(amount)).to eq(Calculations::LABEL_DEBIT) if amount.negative?
      expect(subject.balance_label(amount)).to eq(Calculations::LABEL_SETTLED) if amount.zero?
      expect(subject.balance_label(amount)).to eq(Calculations::LABEL_CREDIT) if amount.positive?
    SPEC
    normalize_hour: [{ hour: Integer }, <<~SPEC]
      normalized = subject.normalize_hour(hour)
      expect(normalized.between?(0, Calculations::HOURS_PER_DAY - 1)).to eq(true)
      expect(normalized).to eq(hour) if hour.between?(0, Calculations::HOURS_PER_DAY - 1)
      expect(subject.normalize_hour(hour + Calculations::HOURS_PER_DAY)).to eq(normalized)
    SPEC
  }.freeze

  describe "10 common calculations" do
    TEN_CALCULATIONS.each do |name, (params, body)|
      it "proves the correct #{name} and finds a counterexample for the buggy #{name}" do
        good = verify(Calculations, name, params, body)
        expect(good.status).to eq(:proved), "correct #{name}: #{good.inspect}"

        bad = verify(BuggyCalculations, name, params, body)
        expect(bad.status).to eq(:counterexample), "buggy #{name}: #{bad.inspect}"
      end
    end
  end

  describe "ZeroDivisionError and clamp ArgumentError safety checks" do
    it "reports a ZeroDivisionError counterexample whenever a divisor can be zero" do
      two = { dividend: Integer, divisor: Integer }

      %i[raw_div raw_mod raw_div_method raw_modulo_method bad_guard_div].each do |name|
        result = verify(SafetyAndDivisorSamples, name, two,
                        "expect(subject.#{name}(dividend, divisor)).to eq(subject.#{name}(dividend, divisor))")
        expect(result.status).to eq(:counterexample), "#{name}: #{result.inspect}"
        expect(result.counterexample[:divisor]).to eq(0)
        expect(result.message).to include("ZeroDivisionError")
      end

      unguarded_pages = verify(Calculations, :page_count, { total: Integer, per_page: Integer },
                               "expect(subject.page_count(total, per_page)).to be >= 0 if total >= 0")
      expect(unguarded_pages.status).to eq(:counterexample)
      expect(unguarded_pages.counterexample[:per_page]).to eq(0)
      expect(unguarded_pages.message).to include("ZeroDivisionError")

      binding_div = verify(SafetyAndDivisorSamples, :raw_div, two,
                           "q = subject.raw_div(dividend, divisor)\nexpect(q).to eq(q)")
      expect(binding_div.status).to eq(:counterexample)
      expect(binding_div.counterexample[:divisor]).to eq(0)
      expect(binding_div.message).to include("ZeroDivisionError")

      cond_div = verify(SafetyAndDivisorSamples, :raw_div, two,
                        "if (dividend / divisor) > 0\nend\nexpect(dividend).to eq(dividend)")
      expect(cond_div.status).to eq(:counterexample)
      expect(cond_div.counterexample[:divisor]).to eq(0)
      expect(cond_div.message).to include("ZeroDivisionError")

      minitest_div = verify(SafetyAndDivisorSamples, :raw_div, two,
                            "assert_equal(dividend / divisor, SafetyAndDivisorSamples.new.raw_div(dividend, divisor))",
                            syntax: :minitest)
      expect(minitest_div.status).to eq(:counterexample)
      expect(minitest_div.counterexample[:divisor]).to eq(0)
      expect(minitest_div.message).to include("ZeroDivisionError")
    end

    it "proves division when zero divisor is ruled out by method branch or guard" do
      two = { dividend: Integer, divisor: Integer }
      safe = verify(SafetyAndDivisorSamples, :safe_div, two,
                    "expect(subject.safe_div(dividend, divisor)).to eq(0) if divisor.zero?")
      expect(safe.status).to eq(:proved), safe.inspect

      div_claim = "expect(subject.raw_div(dividend, divisor) * divisor + dividend % divisor).to eq(dividend)"
      guarded = verify(SafetyAndDivisorSamples, :raw_div, two, "#{div_claim} if divisor != 0")
      expect(guarded.status).to eq(:proved), guarded.inspect
    end

    it "reports an ArgumentError counterexample whenever clamp(a, b) can have a > b" do
      three = { val: Integer, low: Integer, high: Integer }
      result = verify(SafetyAndDivisorSamples, :raw_clamp, three,
                      "expect(subject.raw_clamp(val, low, high)).to be >= low")
      expect(result.status).to eq(:counterexample), result.inspect
      expect(result.counterexample[:low]).to be > result.counterexample[:high]
      expect(result.message).to include("ArgumentError")

      inverted = verify(SafetyAndDivisorSamples, :inverted_clamp, { val: Integer },
                        "expect(subject.inverted_clamp(val)).to eq(subject.inverted_clamp(val))")
      expect(inverted.status).to eq(:counterexample), inverted.inspect
      expect(inverted.message).to include("ArgumentError")
    end

    it "confirms a different exception in the proof from the one checked in the target" do
      result = verify(SafetyAndDivisorSamples, :raw_clamp, { val: Integer, low: Integer, high: Integer },
                      "expect(subject.raw_clamp(val, 0, 10)).to eq(low / high)")
      expect(result.status).to eq(:counterexample), result.inspect
      expect(result.message).to include("ZeroDivisionError")
      expect(result.counterexample[:high]).to eq(0)
    end

    it "proves a quotient identity after repeated local updates" do
      body = ["x = dividend", *(["x = x + x"] * 6),
              "expect(subject.raw_div(x, divisor) * divisor + x % divisor).to eq(x) if divisor.positive?"]
      result = verify(SafetyAndDivisorSamples, :raw_div, { dividend: Integer, divisor: Integer }, body.join("\n"))
      expect(result.status).to eq(:proved), result.inspect
    end

    it "proves clamp when min <= max is guaranteed by branch or guard" do
      three = { val: Integer, low: Integer, high: Integer }
      guarded = verify(SafetyAndDivisorSamples, :raw_clamp, three,
                       "expect(subject.raw_clamp(val, low, high).between?(low, high)).to eq(true) if low <= high")
      expect(guarded.status).to eq(:proved), guarded.inspect

      safe = verify(SafetyAndDivisorSamples, :safe_clamp, three,
                    "expect(subject.safe_clamp(val, low, high).between?(low, high)).to eq(true) if low <= high")
      expect(safe.status).to eq(:proved), safe.inspect
    end
  end

  describe "positive and negative divisor agreement with Ruby" do
    it "proves concrete Ruby results for /, %, div and modulo across positive and negative signs" do
      pairs = [[7, 2], [7, -2], [-7, 2], [-7, -2], [6, 2], [6, -2], [-6, 2], [-6, -2], [0, 3], [0, -3]]
      ruby = SafetyAndDivisorSamples.new
      %i[raw_div raw_mod raw_div_method raw_modulo_method].each do |name|
        lines = pairs.map do |a, b|
          expected = ruby.public_send(name, a, b)
          "expect(subject.#{name}(#{a}, #{b})).to eq(#{expected})"
        end
        result = verify(SafetyAndDivisorSamples, name, { dividend: Integer, divisor: Integer }, lines.join("\n"))
        expect(result.status).to eq(:proved), "#{name}: #{result.inspect}"
      end
    end

    it "proves floor-modulo sign bounds for negative divisors as well as positive divisors" do
      two = { dividend: Integer, divisor: Integer }
      result = verify(SafetyAndDivisorSamples, :raw_mod, two, <<~SPEC)
        if divisor < 0
          rem = subject.raw_mod(dividend, divisor)
          expect(rem).to be <= 0
          expect(rem).to be > divisor
          expect(divisor * (dividend / divisor) + rem).to eq(dividend)
        end
      SPEC
      expect(result.status).to eq(:proved), result.inspect
    end
  end
end
# rubocop:enable Metrics/BlockLength
