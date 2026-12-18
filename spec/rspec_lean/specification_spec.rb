# frozen_string_literal: true

# Fixture class used by specification and adapter tests.
class Calculator
  def add(left, right) = left + right
  def increment(value) = value + 1
  def max(left, right) = [left, right].max
  def absolute(number) = number.negative? ? -number : number
end

RSpec.describe RSpecLean::Specification do
  it "stores target, method_name, ordered parameters, clauses, and returns" do
    pre = ->(_a, b) { b != 0 }
    post = ->(r, _a, _b) { r.is_a?(Integer) }
    ret = ->(a, b) { a + b }
    spec = described_class.new(
      target: Calculator, method_name: "add", parameters: { a: Integer, b: Integer },
      preconditions: [pre], postconditions: [post], returns: ret
    )

    expect(spec.target).to eq(Calculator)
    expect(spec.method_name).to eq(:add)
    expect(spec.parameters.keys).to eq(%i[a b])
    expect(spec.preconditions).to eq([pre])
    expect(spec.postconditions).to eq([post])
    expect(spec.returns).to eq(ret)
  end
end

RSpec.describe RSpecLean::Specification, "immutability and equality" do
  it "is immutable and freezes internal collections against external mutation" do
    params = { a: Integer, b: Integer }
    pre = [->(a, _b) { a >= 0 }]
    post = [->(r) { r >= 0 }]
    spec = described_class.new(target: Calculator, method_name: :add, parameters: params,
                               preconditions: pre, postconditions: post)
    params[:c] = Integer
    pre.clear
    post.clear

    expect(spec).to be_frozen
    expect(spec.parameters).to be_frozen
    expect(spec.preconditions).to be_frozen
    expect(spec.postconditions).to be_frozen
    expect(spec.parameters).to eq(a: Integer, b: Integer)
    expect(spec.preconditions.size).to eq(1)
    expect(spec.postconditions.size).to eq(1)
  end

  it "treats parameter order as significant in equality" do
    first = described_class.new(target: Calculator, method_name: :add, parameters: { a: Integer, b: Integer })
    second = described_class.new(target: Calculator, method_name: :add, parameters: { b: Integer, a: Integer })

    expect(first).not_to eq(second)
    expect(first).to eq(first.with(method_name: :add))
  end
end
