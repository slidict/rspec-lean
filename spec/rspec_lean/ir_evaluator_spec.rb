# frozen_string_literal: true

require "spec_helper"
require "tempfile"
require_relative "../support/sample_lists"
require_relative "../fixtures/integration/calculators"

# Pure target methods exercising every supported Ruby expression form for
# differential comparison against RSpecLean::IR::Evaluator.
class IrEvaluatorFixtures
  # rubocop:disable Naming/MethodParameterName, Style/MinMaxComparison, Style/StringConcatenation
  def arithmetic(a, b)
    sum = a + b
    diff = a - b
    prod = -a * b
    sum + diff + prod + (a - b).abs
  end

  def comparisons(a, b)
    (a < b) && (a <= b) && (b > a) && (b >= a) && (a != b) && !(a == b)
  end

  def logic(flag, other)
    (!flag && other) || (flag && !other)
  end

  def branches(a)
    if a < 0
      -a
    elsif a == 0
      0
    else
      a * 2
    end
  end

  def local_shadowing(a)
    x = a + 1
    x = x * 2
    x - 3
  end

  def string_ops(left, right)
    "#{left}:#{right}" + "!"
  end

  def array_ops(xs, ys)
    xs != ys
  end

  def short_circuit_and(xs, idx)
    (idx >= 0 && idx <= 10) && (xs.fetch(idx, 0) == 0)
  end

  def short_circuit_or(xs, idx)
    (idx < 0 || idx > 10) || (xs.fetch(idx, 0) == 0)
  end

  def short_circuit_if(xs, idx)
    if idx >= 0 && idx <= 10
      xs.fetch(idx, 0)
    else
      -1
    end
  end
  # rubocop:enable Naming/MethodParameterName, Style/MinMaxComparison, Style/StringConcatenation
end

RSpec.describe RSpecLean::IR::Evaluator do
  include ArrayProofs

  let(:ir) { RSpecLean::IR }

  def validate_method(klass, name, types, body, kind: :instance)
    decls = types.map { |key, type| "#{key}: #{type_label(type)}" }.join(", ")
    selector = kind == :singleton ? %(".#{name}") : ":#{name}"
    Tempfile.create do |file|
      file.write("prove #{selector}, #{decls} do |#{types.keys.join(', ')}|\n#{body}\nend\n")
      file.flush
      spec = RSpecLean::Specification.new(klass, name, types, proc { raise "block ran" },
                                          :rspec, [file.path, 1], kind)
      RSpecLean::Analyzer::Validator.new.validate(spec)
    end
  end

  def type_label(type)
    return "[Integer]" if type.is_a?(Array)
    return "RSpecLean::Boolean" if type == RSpecLean::Boolean

    type.name
  end

  describe "differential agreement with Ruby across all supported expression forms" do
    let(:integers) { [-(2**100), -(2**63), -3, -1, 0, 1, 2, (2**63) - 1, 2**100] }
    let(:booleans) { [false, true] }
    let(:strings) { ["", "a", "é", "e\u0301", "🙂", "\0\n\"\\", "#exit"] }
    let(:arrays) { [[], [0], [1], [-1], [2, 2], [-3, 0, 3, 3]] }
    let(:fixture) { IrEvaluatorFixtures.new }

    it "matches Ruby on integer arithmetic, unary minus, abs, and local bindings" do
      theorem = validate_method(IrEvaluatorFixtures, :arithmetic, { a: Integer, b: Integer },
                                "expect(subject.arithmetic(a, b)).to eq(subject.arithmetic(a, b))")
      integers.product(integers).each do |a_val, b_val|
        expect(described_class.evaluate(theorem.target.body, { a: a_val, b: b_val }))
          .to eq(fixture.arithmetic(a_val, b_val))
      end
    end

    it "matches Ruby on all comparison operators" do
      theorem = validate_method(IrEvaluatorFixtures, :comparisons, { a: Integer, b: Integer },
                                "expect(subject.comparisons(a, b)).to eq(subject.comparisons(a, b))")
      integers.product(integers).each do |a_val, b_val|
        expect(described_class.evaluate(theorem.target.body, { a: a_val, b: b_val }))
          .to eq(fixture.comparisons(a_val, b_val))
      end
    end

    it "matches Ruby on boolean logic, negation, and conditionals" do
      logic = validate_method(IrEvaluatorFixtures, :logic, { flag: RSpecLean::Boolean, other: RSpecLean::Boolean },
                              "expect(subject.logic(flag, other)).to eq(subject.logic(flag, other))")
      booleans.product(booleans).each do |flag, other|
        expect(described_class.evaluate(logic.target.body, { flag:, other: })).to eq(fixture.logic(flag, other))
      end

      branches = validate_method(IrEvaluatorFixtures, :branches, { a: Integer },
                                 "expect(subject.branches(a)).to eq(subject.branches(a))")
      integers.each do |val|
        expect(described_class.evaluate(branches.target.body, { a: val })).to eq(fixture.branches(val))
      end
    end

    it "matches Ruby on local shadowing in function bodies" do
      theorem = validate_method(IrEvaluatorFixtures, :local_shadowing, { a: Integer },
                                "expect(subject.local_shadowing(a)).to eq(subject.local_shadowing(a))")
      integers.each do |val|
        expect(described_class.evaluate(theorem.target.body, { a: val })).to eq(fixture.local_shadowing(val))
      end
    end

    it "matches Ruby on UTF-8 strings, concatenation, interpolation, and optional returns" do
      str_theorem = validate_method(IrEvaluatorFixtures, :string_ops, { left: String, right: String },
                                    "expect(subject.string_ops(left, right)).to eq(subject.string_ops(left, right))")
      strings.product(strings).each do |left, right|
        expect(described_class.evaluate(str_theorem.target.body, { left:, right: }))
          .to eq(fixture.string_ops(left, right))
      end

      label = Label.new
      format_theorem = validate_method(Label, :format, { text: String, enabled: RSpecLean::Boolean },
                                       "expect(subject.format(text, enabled)).to eq(subject.format(text, enabled))")
      flag_theorem = validate_method(Label, :flag, { enabled: RSpecLean::Boolean },
                                     "expect(subject.flag(enabled)).to eq(subject.flag(enabled))")
      pos_theorem = validate_method(Label, :position, { enabled: RSpecLean::Boolean },
                                    "expect(subject.position(enabled)).to eq(subject.position(enabled))")

      strings.product(booleans).each do |text, enabled|
        expect(described_class.evaluate(format_theorem.target.body, { text:, enabled: }))
          .to eq(label.format(text, enabled))
      end
      booleans.each do |enabled|
        expect(described_class.evaluate(flag_theorem.target.body, { enabled: })).to eq(label.flag(enabled))
        expect(described_class.evaluate(pos_theorem.target.body, { enabled: })).to eq(label.position(enabled))
      end
    end

    it "keeps false distinct from nil in optional comparisons" do
      flag_theorem = validate_method(Label, :flag, { enabled: RSpecLean::Boolean },
                                     "expect(subject.flag(enabled)).to be_nil")
      holds_true, left_true, right_true, op = described_class.evaluate_claim(
        flag_theorem.obligations.first.claim, { enabled: true }, flag_theorem.target
      )
      expect([holds_true, left_true, right_true, op]).to eq([false, false, nil, :==])

      holds_false, left_false, right_false, = described_class.evaluate_claim(
        flag_theorem.obligations.first.claim, { enabled: false }, flag_theorem.target
      )
      expect([holds_false, left_false, right_false]).to eq([true, nil, nil])
    end

    it "matches Ruby on class methods, eigenclass methods, module_function, and reordered keywords" do
      shift = validate_method(ClassMethodCalculator, :shift, { base: Integer, delta: Integer },
                              "expect(described_class.shift(base, delta:)).to eq(base + delta)", kind: :singleton)
      diff = validate_method(ClassMethodCalculator, :difference, { minuend: Integer, subtrahend: Integer },
                             "expect(described_class.difference(subtrahend:, minuend:)).to eq(minuend - subtrahend)",
                             kind: :singleton)
      clamp = validate_method(ModuleFunctionCalculator, :clamp_nonneg, { value: Integer },
                              "expect(described_class.clamp_nonneg(value:)).to be >= 0", kind: :singleton)

      [-5, 0, 7].product([-3, 0, 4]).each do |x_val, y_val|
        expect(described_class.evaluate(shift.obligations.first.claim.left, { base: x_val, delta: y_val },
                                        shift.target)).to eq(ClassMethodCalculator.shift(x_val, delta: y_val))
        expect(described_class.evaluate(diff.obligations.first.claim.left, { minuend: x_val, subtrahend: y_val },
                                        diff.target)).to eq(ClassMethodCalculator.difference(subtrahend: y_val,
                                                                                             minuend: x_val))
      end
      [-5, 0, 7].each do |val|
        expect(described_class.evaluate(clamp.obligations.first.claim.left, { value: val }, clamp.target))
          .to eq(ModuleFunctionCalculator.clamp_nonneg(value: val))
      end
    end

    it "matches Ruby on all supported array operations and iterations" do
      ruby = SampleLists.new
      unary_methods = %i[doubled positives filtered non_positives positive_count any_negative
                         all_negative total sizes blank backwards squared_sum]
      unary_methods.each do |name|
        theorem = proof(name, "expect(subject.#{name}(xs)).to eq(subject.#{name}(xs))")
        arrays.each do |xs|
          expect(described_class.evaluate(theorem.target.body, { xs: })).to eq(ruby.public_send(name, xs))
        end
      end

      %i[joined same nested].each do |name|
        theorem = proof(name, "expect(subject.#{name}(xs, ys)).to eq(subject.#{name}(xs, ys))")
        arrays.product(arrays).each do |xs, ys|
          expect(described_class.evaluate(theorem.target.body, { xs:, ys: })).to eq(ruby.public_send(name, xs, ys))
        end
      end

      neq_theorem = validate_method(IrEvaluatorFixtures, :array_ops, { xs: [Integer], ys: [Integer] },
                                    "expect(subject.array_ops(xs, ys)).to eq(subject.array_ops(xs, ys))")
      arrays.product(arrays).each do |xs, ys|
        expect(described_class.evaluate(neq_theorem.target.body, { xs:, ys: })).to eq(fixture.array_ops(xs, ys))
      end
    end

    it "matches Ruby on include?, fetch, array literals, closures, and block parameter shadowing" do
      ruby = SampleLists.new
      contains = proof(:contains, "expect(subject.contains(xs, value)).to eq(subject.contains(xs, value))")
      arrays.product([-3, 0, 1, 2, 9]).each do |xs, value|
        expect(described_class.evaluate(contains.target.body, { xs:, value: })).to eq(ruby.contains(xs, value))
      end

      shifted = proof(:shifted, "expect(subject.shifted(xs, offset)).to eq(subject.shifted(xs, offset))")
      shadowed = proof(:shadowed, "expect(subject.shadowed(xs, x)).to eq(subject.shadowed(xs, x))")
      arrays.product([-2, 0, 5]).each do |xs, num|
        expect(described_class.evaluate(shifted.target.body, { xs:, offset: num })).to eq(ruby.shifted(xs, num))
        expect(described_class.evaluate(shadowed.target.body, { xs:, x: num })).to eq(ruby.shadowed(xs, num))
      end

      lit = proof(:literal, "expect(subject.literal(num)).to eq(subject.literal(num))")
      [-5, 0, 7].each do |num|
        expect(described_class.evaluate(lit.target.body, { num: })).to eq(ruby.literal(num))
      end

      at = proof(:at, "expect(subject.at(xs, index)).to eq(subject.at(xs, index))")
      long_min = RbConfig::LIMITS.fetch("LONG_MIN")
      long_max = RbConfig::LIMITS.fetch("LONG_MAX")
      indexes = [long_min, -5, -4, -1, 0, 1, 3, 4, long_max]
      arrays.product(indexes).each do |xs, index|
        expect(described_class.evaluate(at.target.body, { xs:, index: })).to eq(ruby.at(xs, index))
      end

      [long_min - 1, long_max + 1].each do |overflow|
        expect { ruby.at([], overflow) }.to raise_error(RangeError)
        expect { described_class.evaluate(at.target.body, { xs: [], index: overflow }) }.to raise_error(RangeError)
      end
    end

    it "short-circuits &&, ||, and if like Ruby without evaluating skipped branches" do
      overflow = RbConfig::LIMITS.fetch("LONG_MAX") + 1
      %i[short_circuit_and short_circuit_or short_circuit_if].each do |name|
        theorem = validate_method(IrEvaluatorFixtures, name, { xs: [Integer], idx: Integer },
                                  "expect(subject.#{name}(xs, idx)).to eq(subject.#{name}(xs, idx))")
        [-1, 0, overflow].each do |idx|
          expect(described_class.evaluate(theorem.target.body, { xs: [0, 1], idx: }))
            .to eq(fixture.public_send(name, [0, 1], idx))
        end
      end
    end
  end
end
