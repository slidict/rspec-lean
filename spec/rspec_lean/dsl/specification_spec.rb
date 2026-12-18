# frozen_string_literal: true

# Fixture class used by specification and adapter tests.
class Calculator
  def add(left, right) = left + right
  def increment(value) = value + 1
  def max(left, right) = [left, right].max
  def absolute(number) = number.negative? ? -number : number
end

RSpec.describe RSpecLean::Dsl::Specification, "valid specifications" do
  it "builds a specification with forall, requires, repeated ensures, and returns" do
    spec = described_class.build(Calculator, :add) do
      forall a: Integer, b: Integer
      requires { |a, _b| a >= 0 }
      ensures { |r| r >= 0 }
      ensures { |r, a| r >= a }
      ensures { |r, a, b| r == a + b }
      returns { |a, b| a + b }
    end

    expect(spec.target).to eq(Calculator)
    expect(spec.method_name).to eq(:add)
    expect(spec.parameters).to eq(a: Integer, b: Integer)
    expect(spec.preconditions.size).to eq(1)
    expect(spec.postconditions.size).to eq(3)
    expect(spec.returns).not_to be_nil
  end
end

RSpec.describe RSpecLean::Dsl::Specification, "single-clause specifications" do
  it "builds a specification with ensures alone or returns alone" do
    ensures_only = described_class.build(Calculator, :absolute) do
      forall a: Integer
      ensures { |r| r >= 0 }
    end
    returns_only = described_class.build(Calculator, :increment) do
      forall a: Integer
      returns { |a| a + 1 }
    end

    expect(ensures_only.returns).to be_nil
    expect(ensures_only.postconditions.size).to eq(1)
    expect(returns_only.postconditions).to be_empty
    expect(returns_only.returns).not_to be_nil
  end
end

RSpec.describe RSpecLean::Dsl::Specification, "forall errors" do
  it "raises SpecificationError when forall is missing" do
    expect { described_class.build(Calculator, :add) { returns { |a, b| a + b } } }
      .to raise_error(RSpecLean::SpecificationError)
  end

  it "raises SpecificationError when forall is declared twice" do
    expect do
      described_class.build(Calculator, :add) do
        forall a: Integer, b: Integer
        forall a: Integer, b: Integer
        returns { |a, b| a + b }
      end
    end.to raise_error(RSpecLean::SpecificationError)
  end
end

RSpec.describe RSpecLean::Dsl::Specification, "returns and ensures requirement errors" do
  it "raises SpecificationError when returns is declared twice" do
    expect do
      described_class.build(Calculator, :add) do
        forall a: Integer, b: Integer
        returns { |a, b| a + b }
        returns { |a, b| a + b }
      end
    end.to raise_error(RSpecLean::SpecificationError)
  end

  it "raises SpecificationError when neither returns nor ensures is declared" do
    expect do
      described_class.build(Calculator, :add) do
        forall a: Integer, b: Integer
        requires { |a, b| a != b }
      end
    end.to raise_error(RSpecLean::SpecificationError)
  end
end

RSpec.describe RSpecLean::Dsl::Specification, "requires and returns arity errors" do
  it "raises SpecificationError when requires arity does not match parameters" do
    expect do
      described_class.build(Calculator, :add) do
        forall a: Integer, b: Integer
        requires { |a| a > 0 }
        returns { |a, b| a + b }
      end
    end.to raise_error(RSpecLean::SpecificationError)
  end

  it "raises SpecificationError when returns arity does not match parameters" do
    expect do
      described_class.build(Calculator, :add) do
        forall a: Integer, b: Integer
        returns { |a| a + 1 }
      end
    end.to raise_error(RSpecLean::SpecificationError)
  end
end

RSpec.describe RSpecLean::Dsl::Specification, "ensures arity errors" do
  it "raises SpecificationError when ensures takes zero arguments" do
    expect do
      described_class.build(Calculator, :add) do
        forall a: Integer, b: Integer
        ensures { true }
      end
    end.to raise_error(RSpecLean::SpecificationError)
  end

  it "raises SpecificationError when ensures takes more than result plus parameters" do
    expect do
      described_class.build(Calculator, :add) do
        forall a: Integer, b: Integer
        ensures { |r, a, b, extra| r == a + b + extra }
      end
    end.to raise_error(RSpecLean::SpecificationError)
  end
end
