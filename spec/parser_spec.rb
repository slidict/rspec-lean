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
   "def m; end; class_eval('def m; end')", "def m; end; def m; end"].each do |code|
    it "rejects #{code}" do
      expect { described_class.new(code, "test.rb").parse(1, :m) }
        .to raise_error(RSpecLean::SpecificationError, /test.rb:1/)
    end
  end
end

RSpec.describe RSpecLean::Parser::RubyParser, "singleton definitions" do
  include_context "source strings"

  [
    "class A; def self.m; 1; end; end", "class A; class << self; def m; 2; end; end; end",
    "module M; module_function def m; 3; end; end", "module M; def m; 4; end; module_function :m; end",
    "module M; module_function; def m; 5; end; end", "class A; def m; 1; end; def self.m; 2; end; end"
  ].each do |code|
    it "parses singleton definition in #{code}" do
      expect(described_class.new(code, "test.rb").parse(1, :m, kind: :singleton).name).to eq(:m)
    end
  end

  [
    "class A; def m; 1; end; end", "module M; def m; 1; end; end",
    "module M; module_function; private; def m; 1; end; end", "module M; module_function; public; def m; 1; end; end",
    "class A; def A.m; 1; end; end", "class A; class << other; def m; 1; end; end; end",
    "class A; class << self; def self.m; 1; end; end; end",
    "class A; class << self; class << self; def m; 1; end; end; end",
    "class A; class << self; class B; def m; 1; end; end; end; end",
    "class A; define_singleton_method(:m) { 1 }; end",
    "class A; def self.m; 1; end; instance_eval('def m; 2; end'); end"
  ].each do |code|
    it "rejects non-singleton or unsupported definition in #{code}" do
      expect { described_class.new(code, "test.rb").parse(1, :m, kind: :singleton) }
        .to raise_error(RSpecLean::SpecificationError, /test.rb:1/)
    end
  end
end

RSpec.describe RSpecLean::Parser::RubyParser, "dynamic definitions" do
  include_context "source strings"

  # A definition on another line of the same class or module can replace the proved method.
  [
    ["class A\ndef m; 1; end\ndefine_method(:m) { 2 }\nend", :instance],
    ["class A\ndef m; 1; end\nclass_eval('def m; 2; end')\nend", :instance],
    ["class A\ndef self.m; 1; end\ndefine_singleton_method(:m) { 2 }\nend", :singleton],
    ["class A\nclass << self; def m; 1; end; end\ninstance_eval('def m; 2; end')\nend", :singleton],
    ["module M\nmodule_function def m; 1; end\nmodule_eval('def m; 2; end')\nend", :singleton]
  ].each do |code, kind|
    it "rejects a #{kind} target when its body is #{code.inspect}" do
      expect { described_class.new(code, "test.rb").parse(2, :m, kind:) }
        .to raise_error(RSpecLean::SpecificationError, /test.rb:3:1: unsupported/)
    end
  end

  it "allows dynamic definitions that belong to another class" do
    code = "class A\ndef m; 1; end\nend\nclass B\ndefine_method(:m) { 2 }\nend"
    expect(described_class.new(code, "test.rb").parse(2, :m).name).to eq(:m)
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

RSpec.describe RSpecLean::Parser::SpecificationParser, "logical operators" do
  include_context "proof strings"

  %w[and or].each do |operator|
    it "reports keyword #{operator} at the expression position" do
      code = "prove :m, a: Integer do |a|\n  assert((a > 0 #{operator} a < 2))\nend"
      expect { parse(code) }.to raise_error(RSpecLean::SpecificationError, /proof.rb:2:11: unsupported/)
    end
  end

  it "accepts symbolic conjunction and disjunction" do
    expect { parse("prove(:m, a: Integer) { |a| assert(a > 0 && (a < 2 || a > 4)) }") }.not_to raise_error
  end
end

RSpec.describe RSpecLean::Parser::SpecificationParser, "custom subjects" do
  include_context "proof strings"

  let(:proof) { "prove(:m, a: Integer) { |a| assert(subject.m(a)) }" }

  it "accepts examples declared without blocks" do
    pending_examples = 'it "todo"; xit; pending "later"; skip'
    expect { parse("describe(Calc) { #{pending_examples}; #{proof} }") }.not_to raise_error
  end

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

RSpec.describe RSpecLean::Parser::SpecificationParser, "receiver identity" do
  include_context "proof strings"

  %w[subject described_class.new].each do |receiver|
    it "rejects #{receiver} in Minitest" do
      code = "assert_proof(Integer, :m, a: Integer) { |a| assert(#{receiver}.m(a)) }"
      expect { parse(code) }.to raise_error(RSpecLean::SpecificationError)
    end
  end
end

RSpec.describe RSpecLean::Parser::SpecificationParser, "singleton receivers and keyword calls" do
  include_context "proof strings"

  before { stub_const("MathMod", Module.new) }

  it "accepts singleton receivers and keyword call arguments in both syntaxes" do
    rspec_kw = "prove('.shift', base: Integer, delta: Integer) { |base, delta| " \
               "expect(described_class.shift(base, delta:)).to eq(base + delta) }"
    minitest_kw = "assert_proof(MathMod, '.shift', base: Integer, delta: Integer) { |base, delta| " \
                  "assert_equal(base + delta, MathMod.shift(base, delta: delta)) }"
    [rspec_kw, minitest_kw].each do |code|
      parsed = described_class.new(code, "proof.rb").parse(1, method_parameters: %i[base delta], kind: :singleton,
                                                              keyword_parameters: [:delta])
      expect(parsed.method_name).to eq(:shift)
    end
  end
end

RSpec.describe RSpecLean::Parser::SpecificationParser, "invalid singleton and keyword calls" do
  include_context "proof strings"

  before { stub_const("MathMod", Module.new) }

  [["prove('.m', a: Integer) { |a| expect(subject.m(a)).to eq(a) }", [:a], :singleton, []],
   ["prove('.m', a: Integer) { |a| expect(described_class.new.m(a)).to eq(a) }", [:a], :singleton, []],
   ["prove(:m, a: Integer) { |a| expect(described_class.m(a)).to eq(a) }", [:a], :instance, []],
   ["assert_proof(MathMod, '.m', a: Integer) { |a| assert_equal(a, described_class.m(a)) }", [:a], :singleton, []],
   ["assert_proof(MathMod, '.m', a: Integer) { |a| assert_equal(a, MathMod.new.m(a)) }", [:a], :singleton, []],
   ["prove(:s, a: Integer, b: Integer) { |a, b| expect(subject.s(a, b)).to eq(a) }", %i[a b], :instance, %i[a b]],
   ["prove(:s, a: Integer, b: Integer) { |a, b| expect(subject.s({ a: a, b: b })).to eq(a) }",
    %i[a b], :instance, %i[a b]],
   ["prove(:s, a: Integer, b: Integer) { |a, b| expect(subject.s(a: a)).to eq(a) }", %i[a b], :instance, %i[a b]],
   ["prove(:s, a: Integer, b: Integer) { |a, b| expect(subject.s(a: a, a: b)).to eq(a) }", %i[a b], :instance, %i[a b]],
   ["prove(:s, a: Integer, b: Integer) { |a, b| expect(subject.s(a: a, b: b, c: 1)).to eq(a) }",
    %i[a b], :instance, %i[a b]],
   ["prove(:s, a: Integer, b: Integer) { |a, b| expect(subject.s(a: a, **b)).to eq(a) }", %i[a b], :instance, %i[a b]],
   ["prove(:s, a: Integer, b: Integer) { |a, b| expect(subject.s('a' => a, 'b' => b)).to eq(a) }",
    %i[a b], :instance, %i[a b]]].each do |code, method_parameters, kind, keyword_parameters|
    it "rejects #{code}" do
      expect do
        described_class.new(code, "proof.rb").parse(1, method_parameters:, kind:, keyword_parameters:)
      end.to raise_error(RSpecLean::SpecificationError)
    end
  end
end

RSpec.describe RSpecLean::Parser::SpecificationParser, "lexical resolution" do
  include_context "proof strings"

  def billing_proof(receiver)
    code = "module Billing; RSpec.describe ::Calculator do " \
           "prove(:m) { assert(#{receiver}.new.m) }; end; end"
    described_class.new(code, "proof.rb").parse(1, target_name: "Calculator", method_parameters: [])
  end

  before do
    stub_const("Calculator", Class.new)
    stub_const("Billing", Module.new)
    stub_const("Billing::Calculator", Class.new)
  end

  it "rejects lexical shadowing" do
    expect { billing_proof("Calculator") }.to raise_error(RSpecLean::SpecificationError)
  end

  it "accepts an absolute constant and a lexical alias for the target" do
    stub_const("Billing::Alias", Calculator)
    expect { billing_proof("::Calculator") }.not_to raise_error
    expect { billing_proof("Alias") }.not_to raise_error
  end

  it "resolves the Minitest declaration and receiver separately" do
    code = "module Billing; assert_proof(::Calculator, :m) { assert(Calculator.new.m) }; end"
    expect { parse(code, 1, []) }.to raise_error(RSpecLean::SpecificationError)
  end
end

RSpec.describe RSpecLean::Parser::SpecificationParser, "leading :: lexical resolution" do
  include_context "source strings"

  before do
    stub_const("Billing", Module.new)
    stub_const("Billing::Calculator", Class.new)
    stub_const("Other", Module.new)
    stub_const("Other::Billing", Module.new)
    stub_const("Other::Billing::Calculator", Class.new)
  end

  it "resolves leading :: lexical scopes from the root instead of enclosing modules" do
    %w[class module].each do |keyword|
      code = "module Other; #{keyword} ::Billing; RSpec.describe Calculator do " \
             "prove(:m) { assert(Calculator.new.m) }; end; end; end"
      parser = described_class.new(code, "proof.rb")
      expect { parser.parse(1, target_name: "Billing::Calculator", method_parameters: []) }.not_to raise_error
    end
  end
end

RSpec.describe RSpecLean::Parser::SpecificationParser, "constant_name" do
  include_context "source strings"

  let(:parser) { described_class.new("", "proof.rb") }
  let(:leaf_a) { Prism.parse("A").value.statements.body.first }
  let(:leaf_b) { Prism.parse("B").value.statements.body.first }

  before { parser }

  { "A::B" => "A::B", "::A::B" => "::A::B", "::A" => "::A" }.each do |source, expected|
    it "formats #{source} using the active Prism API" do
      node = Prism.parse(source).value.statements.body.first
      expect(parser.send(:constant_name, node)).to eq(expected)
    end
  end

  it "supports Prism nodes exposing #child instead of #name" do
    path = Data.define(:parent, :child)
    expect(parser.send(:constant_name, path.new(leaf_a, leaf_b))).to eq("A::B")
    expect(parser.send(:constant_name, path.new(path.new(nil, leaf_a), leaf_b))).to eq("::A::B")
    expect(parser.send(:constant_name, path.new(nil, leaf_a))).to eq("::A")
  end

  it "supports Prism nodes exposing #name" do
    path = Data.define(:parent, :name)
    expect(parser.send(:constant_name, path.new(leaf_a, :B))).to eq("A::B")
    expect(parser.send(:constant_name, path.new(path.new(nil, :A), :B))).to eq("::A::B")
    expect(parser.send(:constant_name, path.new(nil, :A))).to eq("::A")
  end
end

RSpec.describe RSpecLean::Parser::SpecificationParser, "group definition" do
  include_context "proof strings"

  let(:proof) { "prove(:m, a: Integer) { |a| assert(subject.m(a)) }" }

  ["subject! { other }", "let(:subject) { other }", "let!(:subject) { other }",
   "let(:described_class) { Other }", "let!(:described_class) { Other }",
   "def subject = other", "def described_class = Other", "define_method(:subject) { other }",
   "include_context 'x'", "include_examples 'x'", "it_behaves_like 'x'",
   "[Other].each { |k| subject { k.new } }", "class_exec { subject { other } }",
   "it(subject { other }) { nil }", "send(:subject) { other }", "include Helpers"].each do |setup|
    it "rejects #{setup}" do
      expect { parse("describe(Calc) { #{proof}; #{setup} }") }
        .to raise_error(RSpecLean::SpecificationError, /custom subject/)
    end
  end

  %w[shared_examples shared_examples_for shared_context include_context it_behaves_like
     include_examples feature custom_group].each do |group|
    it "rejects proofs inside #{group}" do
      expect { parse("#{group}('x') { #{proof} }") }.to raise_error(RSpecLean::SpecificationError)
    end
  end
end

RSpec.describe RSpecLean::Parser::SpecificationParser, "group configuration" do
  include_context "proof strings"

  let(:proof) { "prove(:m, a: Integer) { |a| assert(subject.m(a)) }" }

  it "rejects group aliases and configured modules" do
    ["alias_example_group_to :scenario", "include Helpers"].each do |config|
      expect { parse("RSpec.configure { |c| c.#{config} }; describe(Calc) { #{proof} }") }
        .to raise_error(RSpecLean::SpecificationError)
    end
  end

  it "ignores deferred example and hook bodies" do
    expect { parse("describe(Calc) { it { subject }; before { subject }; #{proof} }") }.not_to raise_error
  end

  it "ignores similarly named calls on other receivers" do
    code = "helper.configure; helper.alias_example_group_to(:scenario); describe(Calc) { #{proof} }"
    expect { parse(code) }.not_to raise_error
  end

  ["configure {}", "alias_example_group_to(:scenario)", "::RSpec.configure {}",
   "RSpec.configuration.alias_example_group_to(:scenario)"].each do |configuration|
    it "rejects #{configuration} inside an example" do
      code = "describe(Calc) { it { #{configuration} }; #{proof} }"
      expect { parse(code) }.to raise_error(RSpecLean::SpecificationError, /custom subjects/)
    end
  end
end
