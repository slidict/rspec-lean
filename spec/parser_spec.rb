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
