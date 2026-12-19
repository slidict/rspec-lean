# frozen_string_literal: true

require "rspec_lean"
require "rspec_lean/ir/theorem"

module RSpecLean
  RSpec.shared_context "calculator IR" do
    let(:a) { IR::Variable.new(:a, IR::INTEGER) }
    let(:b) { IR::Variable.new(:b, IR::INTEGER) }
    let(:result) { IR::Variable.new(:result, IR::INTEGER) }
    let(:zero) { IR::Literal.new(0) }
    let(:nonnegative) { binary(:>=, a, zero) }
    let(:params) { [a, b].map { |v| IR::Parameter.new(v.name, v.type) } }
    let(:distance) do
      body = IR::Conditional.new(binary(:>=, a, b), binary(:-, a, b), binary(:-, b, a))
      IR::Function.new(:distance, params, body)
    end
    let(:max) { IR::Function.new(:max, params, IR::Conditional.new(binary(:>=, a, b), a, b)) }
    let(:absolute) do
      body = IR::Conditional.new(binary(:<, a, zero), IR::Unary.new(:-@, a), a)
      IR::Function.new(:absolute, params.take(1), body)
    end

    def binary(operator, left, right) = IR::Binary.new(operator, left, right)
    def call(name, *args) = IR::Call.new(name, args, IR::INTEGER)
    def claim(expr, guard = nil) = IR::Obligation.new(expr, guard)
    def assert_equal_ir(expected, actual) = binary(:==, actual, expected)

    def theorem(target, *claims, bindings: [])
      IR::Theorem.new(target, target.parameters, bindings, claims)
    end
  end

  RSpec.describe IR, "distance" do
    include_context "calculator IR"

    it "normalizes distance equality with reversed assertion arguments" do
      # expect(subject.distance(a, b)).to eq((a - b).abs)
      rspec = theorem(distance, claim(binary(:==, call(:distance, a, b), IR::Unary.new(:abs, binary(:-, a, b)))))
      # assert_equal((a - b).abs, Calculator.new.distance(a, b))
      expected = IR::Unary.new(:abs, binary(:-, a, b))
      minitest = theorem(distance, claim(assert_equal_ir(expected, call(:distance, a, b))))
      expect(rspec).to eq(minitest)
      expect(rspec).to eql(minitest)
      expect({ rspec => true }.fetch(minitest)).to be(true)
    end
  end

  RSpec.describe IR, "max" do
    include_context "calculator IR"

    it "retains three independent max claims under one local binding" do
      # Two be comparisons followed by eq(true).
      rspec = theorem(max, claim(binary(:>=, result, a)), claim(binary(:>=, result, b)),
                      claim(binary(:"||", binary(:==, result, a), binary(:==, result, b))),
                      bindings: [IR::Binding.new(:result, call(:max, a, b))])
      # Two assert_operator calls followed by assert.
      comparisons = [a, b].map { |arg| claim(binary(:>=, result, arg)) }
      assertion = binary(:"||", binary(:==, result, a), binary(:==, result, b))
      minitest = theorem(max, *comparisons, claim(assertion),
                         bindings: [IR::Binding.new(:result, call(:max, a, b))])
      expect(rspec).to eq(minitest)
      expect(rspec.obligations.size).to eq(3)
    end
  end

  RSpec.describe IR, "absolute" do
    include_context "calculator IR"

    it "keeps the absolute guard separate from the universally quantified claim" do
      rspec = theorem(absolute, claim(binary(:==, call(:absolute, a), a), nonnegative))
      minitest = theorem(absolute, claim(assert_equal_ir(a, call(:absolute, a)), binary(:>=, a, zero)))
      expect(rspec).to eq(minitest)
      expect(rspec.obligations.first.guard).to eq(nonnegative)
      expect(rspec.obligations.first.claim.operator).to eq(:==)
    end

    it "checks nested let scopes, arithmetic and logical expressions" do
      value = binary(:*, binary(:+, a, zero), b)
      body = binary(:"&&", IR::Unary.new(:!, binary(:!=, result, a)), binary(:>, result, b))
      function = IR::Function.new(:example, params, IR::Let.new(:result, value, body))
      expect(function.body.type).to eq(IR::BOOLEAN)
      expect { function.with(body:) }.to raise_error(SpecificationError)
    end
  end

  RSpec.describe IR, "immutability" do
    include_context "calculator IR"

    it "owns its locations and collections" do
      file = +"proof.rb"
      location = IR::Location.new(file, 3, 0)
      proof = theorem(distance, IR::Obligation.new(claim: nonnegative, location:))
      file.clear
      params.clear
      expect(proof.target.parameters.size).to eq(2)
      expect(proof.obligations.first.location.file).to eq("proof.rb")
      expect(location.file).to be_frozen
      expect(proof).to be_frozen
      expect(proof.parameters).to be_frozen
      expect(proof.bindings).to be_frozen
      expect(call(:distance, a, b).arguments).to be_frozen
      expect { proof.obligations.clear }.to raise_error(FrozenError)
    end
  end

  RSpec.describe IR, "validation" do
    include_context "calculator IR"

    it "retains unsupported classes and fails verification before dispatch" do
      type = IR.type_for(String)
      expect(IR::Parameter.new(:x, type).type.ruby_class).to be(String)
      spec = Specification.new(Class.new, :example, { x: String }, proc {}, :rspec, ["proof.rb", 1])
      expect(RSpecLean.verify(spec)).to be_unsupported
    end

    it "rejects invalid operators, operand types, guards and empty proofs" do
      %i[/ %].each { |operator| expect { binary(operator, a, b) }.to raise_error(SpecificationError) }
      expect { binary(:+, a, nonnegative) }.to raise_error(SpecificationError)
      expect { claim(nonnegative, a) }.to raise_error(SpecificationError)
      expect { theorem(max) }.to raise_error(SpecificationError)
      expect { theorem(max, claim(binary(:==, call(:distance, a, b), a))) }.to raise_error(SpecificationError)
    end
  end
end

RSpec.describe "IR dependencies" do
  it "keeps the IR independent of frameworks, parsing and external effects" do
    Dir[File.expand_path("../../lib/rspec_lean/ir/*.rb", __dir__)].each do |path|
      expect(File.read(path)).not_to match(/\b(?:Prism|RSpec|Minitest|Open3|IO|File|system)\b/)
    end
  end
end
