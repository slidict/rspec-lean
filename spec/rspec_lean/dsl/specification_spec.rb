# frozen_string_literal: true

require "rspec/core/sandbox"
require "minitest/lean"
require_relative "../../support/calculator"

# Method shapes outside the positional subset.
class InvalidTarget
  def optional(value = 0) = value
  def keyword(value:) = value
  def rest(*value) = value
  def hidden(value) = value
  private :hidden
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
    reject_declaration(Calculator, "increment", a: Integer) { |a| a }
    %i[missing hidden optional keyword rest].each do |name|
      reject_declaration(InvalidTarget, name, value: Integer) { |value| value }
    end
  end

  it "checks keyword names, order, count and types" do
    reject_declaration(Calculator, :increment, x: Integer) { |x| x }
    reject_declaration(Calculator, :increment, a: :integer) { |a| a }
    reject_declaration(Calculator, :add, b: Integer, a: Integer) { |b, a| a + b }
    reject_declaration(Calculator, :add, a: Integer) { |a| a }
  end

  it "requires a matching positional block" do
    reject_declaration(Calculator, :increment, a: Integer)
    reject_declaration(Calculator, :increment, a: Integer) { |x| x }
    reject_declaration(Calculator, :increment, a: Integer) { |*a| a }
    reject_declaration(Calculator, :increment, a: Integer) { |a:| a }
    reject_declaration(Calculator, :add, a: Integer, b: Integer) { |a| a }
    reject_declaration(Calculator, :add, a: Integer, b: Integer) { |b, a| a + b }
  end
end

RSpec.describe RSpecLean::Dsl::Specification, "type support" do
  it "accepts other classes but reports unsupported before delegating" do
    spec = described_class.build(target: Calculator, method_name: :increment, parameters: { a: String },
                                 body: ->(a) { a }, syntax: :rspec, location: [__FILE__, __LINE__])
    expect(RSpecLean.verify(spec).reason).to include("Integer")
  end
end
