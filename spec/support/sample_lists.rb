# frozen_string_literal: true

require "tempfile"

# Methods read by the validator as source. The first group is pure and builds a
# new array; the second group is outside the supported subset.
class SampleLists
  # rubocop:disable Naming/MethodParameterName, Naming/PredicateMethod, Lint/ItWithoutArgumentsInBlock
  def doubled(xs) = xs.map { |x| x * 2 }
  def positives(xs) = xs.select { |x| x > 0 }
  def filtered(xs) = xs.filter { |x| x > 0 }
  def non_positives(xs) = xs.reject { |x| x > 0 }
  def positive_count(xs) = xs.count { |x| x > 0 }
  def any_negative(xs) = xs.any? { |x| x < 0 }
  def all_negative(xs) = xs.all? { |x| x < 0 }
  def total(xs) = xs.sum
  def sizes(xs) = xs.size + xs.length
  def blank(xs) = xs.empty?
  def backwards(xs) = xs.reverse
  def joined(xs, ys) = xs + ys
  def same(xs, ys) = xs == ys
  def at(xs, index) = xs.fetch(index, 0)
  def contains(xs, value) = xs.include?(value)
  def literal(num) = [num, 1, num + 1]
  def shifted(xs, offset) = xs.map { |x| x + offset }
  def nested(xs, ys) = xs.map { |x| ys.count { |y| y == x } }
  def shadowed(xs, x) = xs.map { |x| x + 1 } # rubocop:disable Lint/UnusedMethodArgument

  def squared_sum(xs)
    squares = xs.map { |x| x * x }
    squares.sum
  end

  def first_element(xs) = xs[0]
  def destructive(xs) = xs.map! { |x| x }
  def each_element(xs) = xs.each { |x| x }
  def numbered(xs) = xs.map { _1 }
  def implicit(xs) = xs.map { it }
  def symbol_proc(xs) = xs.map(&:abs)
  def two_parameters(xs) = xs.map { |x, _y| x }
  def statements(xs) = xs.map { |x| y = x; y } # rubocop:disable Style/Semicolon
  def splat(xs) = [*xs]
  def minimum(xs) = xs.min
  def negative_sum(xs) = xs.take(-1)
  # rubocop:enable Naming/MethodParameterName, Naming/PredicateMethod, Lint/ItWithoutArgumentsInBlock
end

# Declarations about SampleLists, written to a file because the validator reads
# source. Parameters named xs and ys are arrays; the others are Integers.
module ArrayProofs
  ARRAY = [Integer].freeze

  def default_types(name)
    SampleLists.instance_method(name).parameters.to_h { |_, key| [key, %i[xs ys].include?(key) ? ARRAY : Integer] }
  end

  def declaration(name, body, syntax, types)
    written = types.map { |key, type| "#{key}: #{type.is_a?(Array) ? '[Integer]' : 'Integer'}" }.join(", ")
    prefix = syntax == :rspec ? "prove" : "assert_proof SampleLists,"
    "#{prefix} :#{name}, #{written} do |#{types.keys.join(', ')}|\n#{body}\nend"
  end

  # Yields the Specification of a declaration with this body, without evaluating it.
  def with_specification(name, body, syntax: :rspec, types: default_types(name), &)
    Tempfile.create do |file|
      file.write(declaration(name, body, syntax, types))
      file.flush
      yield RSpecLean::Specification.new(SampleLists, name, types, proc { raise }, syntax, [file.path, 1])
    end
  end

  def proof(name, body, syntax = :rspec, types: default_types(name))
    with_specification(name, body, syntax:, types:) { |spec| RSpecLean::Analyzer::Validator.new.validate(spec) }
  end

  def validate(text, name, types, syntax)
    Tempfile.create do |file|
      file.write(text)
      file.flush
      spec = RSpecLean::Specification.new(SampleLists, name, types, proc { raise }, syntax, [file.path, 1])
      RSpecLean::Analyzer::Validator.new.validate(spec)
    end
  end
end
