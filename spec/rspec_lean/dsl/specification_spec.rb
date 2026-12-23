# frozen_string_literal: true

require "rspec/core/sandbox"
require "minitest/lean"
require_relative "../../support/calculator"

# Method shapes outside the supported required-positional and required-keyword subset.
class InvalidTarget
  def optional(value = 0) = value
  def opt_keyword(value: 0) = value
  def rest(*value) = value
  def keyrest(**value) = value
  def nokey(**nil) = 0
  def with_block(value, &) = value
  def destructure((value)) = value
  def hidden(value) = value
  private :hidden

  def self.private_cm(value) = value
  private_class_method :private_cm

  class << self
    def opt_cm(value: 0) = value

    private

    def hidden_eigen(value) = value
  end
end

# Pure methods covering class methods, module_function, and required keywords.
class KeywordTarget
  def scale(value:, factor:) = value * factor
  def shift(base, delta:) = base + delta

  def self.double(value:) = value * 2

  class << self
    def combine(base, offset:) = base + offset
  end
end

module ModuleTarget
  module_function

  def triple(value:) = value * 3
  def plain_hidden(value) = value
  private :plain_hidden
end

# Exercises the same rejection through both public entry points.
module DeclarationChecks
  def reject_declaration(target, name, **types, &body)
    expect do
      RSpec::Core::Sandbox.sandboxed do
        RSpec.describe(target) { prove(name, **types, &body) }
      end
    end.to raise_error(RSpecLean::SpecificationError)
    expect do
      Minitest::Test.new("proof").assert_proof(target, name, **types, &body)
    end.to raise_error(RSpecLean::SpecificationError)
  end
end

RSpec.describe RSpecLean::Dsl::Specification do
  include DeclarationChecks

  it "rejects invalid targets and methods in both adapters" do
    reject_declaration(Module.new, :increment, a: Integer) { |a| a }
    reject_declaration(ModuleTarget, :triple, value: Integer) { |value| value }
    reject_declaration(Calculator, "increment", a: Integer) { |a| a }
    [".", "#increment", ".bad name"].each { |bad| reject_declaration(Calculator, bad, a: Integer) { |a| a } }
    reject_declaration(Calculator, :".increment", a: Integer) { |a| a }
    %i[missing hidden optional opt_keyword rest keyrest with_block destructure].each do |name|
      reject_declaration(InvalidTarget, name, value: Integer) { |value| value }
    end
    reject_declaration(InvalidTarget, :nokey) { 0 }
    %w[.missing .private_cm .hidden_eigen .opt_cm].each do |name|
      reject_declaration(InvalidTarget, name, value: Integer) { |value| value }
    end
  end

  it "checks keyword names, order, count and types" do
    reject_declaration(Calculator, :increment, x: Integer) { |x| x }
    reject_declaration(Calculator, :increment, a: :integer) { |a| a }
    reject_declaration(Calculator, :add, b: Integer, a: Integer) { |b, a| a + b }
    reject_declaration(Calculator, :add, a: Integer) { |a| a }
    reject_declaration(KeywordTarget, :scale, factor: Integer, value: Integer) { |factor, value| factor * value }
    reject_declaration(KeywordTarget, :shift, delta: Integer, base: Integer) { |delta, base| base + delta }
  end
end

RSpec.describe RSpecLean::Dsl::Specification, "blocks, singletons and keywords" do
  include DeclarationChecks

  it "requires a matching positional block" do
    reject_declaration(Calculator, :increment, a: Integer)
    reject_declaration(Calculator, :increment, a: Integer) { |x| x }
    reject_declaration(Calculator, :increment, a: Integer) { |*a| a }
    reject_declaration(Calculator, :increment, a: Integer) { |a:| a }
    reject_declaration(KeywordTarget, :scale, value: Integer, factor: Integer) { |value:, factor:| value * factor }
    reject_declaration(Calculator, :add, a: Integer, b: Integer) { |a| a }
    reject_declaration(Calculator, :add, a: Integer, b: Integer) { |b, a| a + b }
  end

  it "accepts class methods, module_function, and required keyword parameters" do
    [
      [KeywordTarget, :scale, { value: Integer, factor: Integer }, ->(value, factor) { value * factor }, :instance],
      [KeywordTarget, :shift, { base: Integer, delta: Integer }, ->(base, delta) { base + delta }, :instance],
      [KeywordTarget, ".double", { value: Integer }, ->(value) { value * 2 }, :singleton],
      [KeywordTarget, ".combine", { base: Integer, offset: Integer }, ->(base, offset) { base + offset }, :singleton],
      [ModuleTarget, ".triple", { value: Integer }, ->(value) { value * 3 }, :singleton]
    ].each do |target, selector, parameters, body, kind|
      spec = described_class.build(target:, method_name: selector, parameters:, body:, syntax: :rspec,
                                   location: [__FILE__, __LINE__])
      expect(spec.kind).to eq(kind)
      expect(spec.method_name).to eq(selector.to_s.delete_prefix(".").to_sym)
    end
  end
end

RSpec.describe RSpecLean::Dsl::Specification, "method kind" do
  it "is decided by the selector alone" do
    fields = { target: KeywordTarget, parameters: { value: Integer }, body: ->(value) { value },
               syntax: :rspec, location: [__FILE__, __LINE__] }
    expect { described_class.build(**fields, method_name: ".double", kind: :singleton) }
      .to raise_error(ArgumentError, /kind/)
    expect { described_class.build(**fields, method_name: :double) }.to raise_error(RSpecLean::SpecificationError)
    expect(described_class.build(**fields, method_name: ".double").kind).to eq(:singleton)
  end
end

RSpec.describe RSpecLean::Dsl::Specification, "type support" do
  it "accepts other classes but reports unsupported before delegating" do
    spec = described_class.build(target: Calculator, method_name: :increment, parameters: { a: String },
                                 body: ->(a) { a }, syntax: :rspec, location: [__FILE__, __LINE__])
    expect(RSpecLean.verify(spec).reason).to include("Integer")
  end
end
