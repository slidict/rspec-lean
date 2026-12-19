# frozen_string_literal: true

require "spec_helper"

RSpec.shared_context "source strings" do
  before do
    expect(File).not_to receive(:read)
    expect(File).not_to receive(:binread)
  end
end

RSpec.describe RSpecLean::Parser::RubyParser do
  include_context "source strings"

  it "distinguishes the same name in different classes" do
    code = "class A; def m; 1; end; end\nclass B; def m; 2; end; end"
    node = described_class.new(code, "test.rb").parse(2, :m)
    expect(node.location.slice).to eq("def m; 2; end")
  end

  ["def m(", "def self.m; end", "class << self; def m; end; end", "def other; end",
   "def m; end; def m; end"].each do |code|
    it "rejects #{code}" do
      expect { described_class.new(code, "test.rb").parse(1, :m) }
        .to raise_error(RSpecLean::SpecificationError, /test.rb:1/)
    end
  end
end

RSpec.shared_context "proof strings" do
  include_context "source strings"

  def parse(code, line = 1, names = [:a])
    described_class.new(code, "proof.rb").parse(line, method_parameters: names)
  end
end

RSpec.describe RSpecLean::Parser::SpecificationParser do
  include_context "proof strings"

  it "uses the block opening line and preserves locations and qualified types" do
    code = "prove(:m,\n a: Types::Int) do |a|\n if a > 0; expect(described_class.new.m(a)).to be < a; end\nend"
    proof = parse(code, 2)
    expect(proof.parameters).to eq(a: "Types::Int")
    expect(proof.body.location.start_line).to eq(3)
  end

  it "rejects ambiguous calls and mismatched signatures" do
    code = "prove(:m, a: Integer) { |a| assert(a) }"
    expect { parse("#{code}; #{code}") }.to raise_error(RSpecLean::SpecificationError, /Ambiguous/)
    expect { parse(code, 1, [:b]) }.to raise_error(RSpecLean::SpecificationError, /must match/)
    expect { parse(code.sub("|a|", "|b|")) }.to raise_error(RSpecLean::SpecificationError, /must match/)
  end

  it "reports a raising block as unsupported without executing it" do
    expect { parse("prove :m, a: Integer do |a|\n raise 'never run'\nend") }
      .to raise_error(RSpecLean::SpecificationError, /proof.rb:2:2: unsupported call_node raise/)
  end

  ["puts(a)", "assert(subject.other(a))", "expect(a).to match(a)", "assert(a) { a }",
   "assert(a.foo)", "assert_operator(a, :send, a)", "assert(@value)", "x = a"].each do |body|
    it "rejects #{body}" do
      expect { parse("prove(:m, a: Integer) { |a| #{body} }") }
        .to raise_error(RSpecLean::SpecificationError, /unsupported/)
    end
  end
end

RSpec.shared_context "addition proofs" do
  include_context "proof strings"

  def proof(body)
    "prove(:add, a: Integer, b: Integer) { |a, b| #{body} }"
  end
end

RSpec.describe RSpecLean::Parser::SpecificationParser, "proof validation" do
  include_context "addition proofs"

  ["assert(x)", "x = a; assert(a)"].each do |body|
    it "rejects captured locals in #{body}" do
      expect { parse("x = 1; #{proof(body)}", 1, %i[a b]) }.to raise_error(RSpecLean::SpecificationError)
    end
  end

  ["r = r + a; assert(r)", "assert(Other.new.add(a, b))",
   "r = b if a > 0; assert(r)", "if a > 0; r = a; else; assert(r); end",
   "assert(subject.add(a))", "assert(subject.add(a, b, a))",
   "assert(subject.add(a, b: b))", "assert(subject.add(a, *b))",
   "assert(subject.add(a, **b))", "assert(subject.add(a, b, &a))", "assert(subject.add(a, b) { a })",
   "assert(if a > b then a end)", "assert(if a > b then a; b else b end)",
   "assert(foo(a) ? a : b)"].each do |body|
    it "rejects #{body}" do
      expect { parse(proof(body), 1, %i[a b]) }.to raise_error(RSpecLean::SpecificationError, /unsupported/)
    end
  end
end

RSpec.describe RSpecLean::Parser::SpecificationParser, "valid expressions" do
  include_context "addition proofs"

  ["assert_equal(a >= b ? a : b, a)", "assert(if a >= b then a else b end)",
   "if a > b; r = a; else; r = b; end; assert(r)",
   "r = a; r = b if a > b; assert(r)", "assert(subject.add(a, b))"].each do |body|
    it "accepts #{body}" do
      expect { parse(proof(body), 1, %i[a b]) }.not_to raise_error
    end
  end
end

RSpec.describe RSpecLean::Parser::SpecificationParser, "custom subjects" do
  include_context "proof strings"

  let(:proof) { "prove(:m, a: Integer) { |a| assert(subject.m(a)) }" }

  it "rejects a custom subject declared after the proof" do
    code = "RSpec.describe(Calc) { #{proof}; subject { OtherCalc.new } }"
    expect { parse(code) }.to raise_error(RSpecLean::SpecificationError, /custom subject/)
  end

  it "rejects an inherited named subject" do
    code = "describe(Calc) { subject(:calc) { OtherCalc.new }; context('nested') { #{proof} } }"
    expect { parse(code) }.to raise_error(RSpecLean::SpecificationError, /custom subject/)
  end

  it "ignores a sibling group's subject" do
    code = "describe(Calc) { context('other') { subject { OtherCalc.new } }; #{proof} }"
    expect { parse(code) }.not_to raise_error
  end
end
