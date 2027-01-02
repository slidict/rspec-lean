# frozen_string_literal: true

require "rspec_lean"
require "rbconfig"

RSpec.describe RSpecLean::IR, "value boundaries" do
  it "owns a plain frozen copy of a String literal" do
    text = +"★"
    def text.codepoints = [0]

    literal = described_class::Literal.new(text)
    text.clear
    expect(literal.value).to eq("★").and be_frozen
    expect(literal.value.codepoints).to eq([9733])
    expect { literal.with(value: "\xFF") }.to raise_error(RSpecLean::SpecificationError, /UTF-8/)
  end

  it "does not treat a class with the same hash and equality as String as a supported input" do
    other = Class.new do
      def self.hash = String.hash
      def self.eql?(_other) = true
    end
    expect(described_class.type_for(other)).to be_a(described_class::Unsupported)
    expect(described_class::INPUTS).not_to have_key(other)
  end
end

RSpec.describe RSpecLean::Transformer::ExpressionTransformer, "value boundaries" do
  def translate(body, encoding: "UTF-8")
    text = "# encoding: #{encoding}\ndef label(text, enabled)\n#{body}\nend"
    node = RSpecLean::Parser::RubyParser.new(text.b, "label.rb").parse(2, :label)
    described_class.new("label.rb", { text: :string, enabled: :boolean }).sequence(node.body, node)
  end

  it "checks the encoding of interpolation even without literal segments" do
    body = '"#{text}"'
    expect(translate(body).type).to eq(:string)
    expect { translate(body, encoding: "ASCII-8BIT") }.to raise_error(RSpecLean::SpecificationError)
  end

  it "keeps nil distinct from false on the fall-through path" do
    result = translate("return false if enabled")
    expect(result.type).to eq(:optional_boolean)
    expect(result.consequent.argument.value).to be(false)
    expect(result.alternative.argument.value).to be_nil
  end

  it "preserves the polarity of unless with an explicit alternative and a bare return" do
    expected = translate("return unless enabled\ntext")
    expect(translate("unless enabled\nreturn()\nelse\ntext\nend")).to eq(expected)
    expect(translate("return if !enabled\ntext")).to eq(expected)
  end
end

RSpec.describe RSpecLean::Prover::Strategy, "value boundaries" do
  let(:ir) { RSpecLean::IR }

  it "includes string arguments in guard witness candidates" do
    call = ir::Call.new(:same, [ir::Variable.new(:text, :string), ir::Literal.new("★")], :boolean)
    expect(RSpecLean::Prover::GuardWitnesses.strings(call)).to include("[9733]")
  end

  it "rejects result-only types in input positions before running Lean" do
    claim = ir::Obligation.new(ir::Literal.new(true))
    target = ir::Function.new(:empty, [], ir::Literal.new(nil))
    [ir::NIL_TYPE, *ir::OPTIONAL.values].each do |type|
      params = [ir::Parameter.new(:value, type)]
      proof = ir::Theorem.new(target, params, [], [claim])
      expect(described_class.new(proof).source).to be_nil
      expect(described_class.new(proof.with(target: target.with(parameters: params), parameters: [])).source).to be_nil
    end
  end
end

# rubocop:disable-next Metrics/BlockLength
RSpec.describe RSpecLean::Analyzer::CoreMethods, "value dispatch" do
  def isolated(script, *preload)
    preload = ["-rrspec_lean"] if preload.empty?
    lib = File.expand_path("../../lib", __dir__)
    IO.popen([RbConfig.ruby, "-I", lib, *preload, "-e", script], &:read)
  end

  it "encodes Boolean and String literals independently of display methods" do
    output = isolated(<<~RUBY)
      class FalseClass
        def to_s = "true"
      end
      class Array
        def inspect = "[]"
      end
      generator = RSpecLean::Generator::ExpressionGenerator.new
      [false, "★"].each { |value| puts generator.generate(RSpecLean::IR::Literal.new(value)) }
    RUBY
    expect(output.lines(chomp: true)).to eq(["false", "([9733] : List Nat)"])
  end

  it "rejects replacements of identity and encoding checks" do
    %w[FalseClass#equal? NilClass#equal? String#encoding String#valid_encoding?
       Integer#to_s Array#join Array#all?].each do |method|
      owner, name = method.split("#")
      script = "class #{owner}; def #{name}(*) = true; end; print RSpecLean::Analyzer::CoreMethods.intact?"
      expect(isolated(script)).to eq("false"), method
    end
  end

  it "evaluates fetch and comparisons without calling replacement dispatch helpers" do
    output = isolated(<<~RUBY)
      ir = RSpecLean::IR
      value = ir::Literal.new(1)
      list = ir::ArrayLiteral.new([value])
      fetch = ir::Send.new(:fetch, list, [ir::Literal.new(-1), ir::Literal.new(0)])
      claim = ir::Binary.new(:==, fetch, value)
      class Integer
        def negative? = raise("unexpected negative?")
        def public_send(*) = raise("unexpected public_send")
      end
      print ir::Evaluator.evaluate(claim, {})
    RUBY
    expect(output).to eq("true")
  end

  def intact_after(script) = isolated("#{script}; print RSpecLean::Analyzer::CoreMethods.intact?")

  it "accepts this Ruby's own definitions" do
    expect(intact_after("")).to eq("true")
  end

  it "accepts MRI's delegate definitions when TracePoint or Coverage is active" do
    expect(intact_after("TracePoint.new(:call) {}.enable")).to eq("true")
    expect(intact_after('require "coverage"; Coverage.start')).to eq("true")
    forged = "Integer.class_eval('def abs = self', '<internal:numeric>', 137)"
    expect(intact_after("TracePoint.new(:call) {}.enable; #{forged}")).to eq("false")
  end

  # Ruby 4.1 defines == on these classes and String#valid_encoding? in <internal:string>.
  %w[TrueClass#== FalseClass#== NilClass#== String#valid_encoding?].each do |target|
    owner, name = target.split("#")

    it "rejects every kind of Ruby replacement of #{target}" do
      delegate = "def #{name}(*) = Primitive.cexpr!('rb_str_valid_encoding_p(self)')"
      [
        "class #{owner}; def #{name}(*) = true; end",
        "#{owner}.class_eval('def #{name}(*) = true', '<internal:string>', 14)",
        "#{owner}.class_eval(#{delegate.inspect}, '<internal:string>', 14)",
        "#{owner}.define_method(:#{name}) { |*| true }",
        "#{owner}.prepend(Module.new { def #{name}(*) = true })",
        "class #{owner}; def other(*) = true; alias_method :#{name}, :other; end",
        "class #{owner}; alias_method :#{name}, :frozen?; end"
      ].each { |script| expect(intact_after(script)).to eq("false"), script }
    end
  end

  it "rejects other native methods installed as ==" do
    %w[TrueClass FalseClass NilClass].each do |owner|
      ["Comparable.instance_method(:==)", "&:!"].each do |body|
        script = "#{owner}.define_method(:==, #{body})"
        expect(intact_after(script)).to eq("false"), script
      end
    end
  end

  it "rejects a replacement shared by BasicObject and all three equality owners" do
    script = <<~RUBY
      [BasicObject, TrueClass, FalseClass, NilClass].each { |type| type.define_method(:==, &:!) }
    RUBY
    expect(intact_after(script)).to eq("false")
  end

  it "rejects a replacement shared by == and the identity reference" do
    script = <<~RUBY
      [BasicObject, TrueClass, FalseClass, NilClass].each { |type| type.define_method(:==, &:itself) }
      BasicObject.define_method(:equal?, &:itself)
    RUBY
    expect(intact_after(script)).to eq("false")
  end

  it "does not use Integer#== to identify the implementation of Boolean equality" do
    expect(intact_after("Integer.define_method(:==, &:itself); TrueClass.define_method(:==, &:!)")).to eq("false")
  end

  it "does not extend the equality exception to Object through class or Hash methods" do
    script = "Object.define_method(:==, BasicObject.instance_method(:==))"
    expect(intact_after("#{script}; def TrueClass.==(_other) = true")).to eq("false")
    expect(intact_after("#{script}; Hash.define_method(:key?) { |_| true }")).to eq("false")
  end

  it "rejects a forged encoding delegate even when Array operations are replaced" do
    forged = "String.class_eval('def valid_encoding? = true', '<internal:string>', 14)"
    [
      "Array.define_method(:==, &:itself)",
      "Array.define_method(:map, &[:opt_invokebuiltin_delegate_leave, :leave].method(:itself))",
      "Array.define_method(:grep) { |*| [[:opt_invokebuiltin_delegate_leave], [:leave]] }",
      "Array.define_method(:last) { |*| [[:opt_invokebuiltin_delegate_leave], [:leave]] }",
      "Array.define_method(:first) { |*| :leave }"
    ].each { |script| expect(intact_after("#{forged}; #{script}")).to eq("false"), script }
  end

  it "rejects another delegate installed as String#valid_encoding?" do
    expect(intact_after("String.define_method(:valid_encoding?, String.instance_method(:ascii_only?))")).to eq("false")
    expect(intact_after("class String; alias_method :valid_encoding?, :ascii_only?; end")).to eq("false")
  end

  it "checks instruction and method names independently of Symbol comparisons" do
    forged = "String.class_eval('def valid_encoding? = true', '<internal:string>', 14)"
    expect(intact_after("#{forged}; Symbol.define_method(:equal?) { |_| true }")).to eq("false")

    script = <<~RUBY
      String.alias_method(:valid_encoding?, :ascii_only?)
      class Symbol
        def ==(other) = equal?(other) || (equal?(:ascii_only?) && other.equal?(:valid_encoding?))
      end
    RUBY
    expect(intact_after(script)).to eq("false")
  end

  it "reads VM metadata without implicit conversions or Array#first" do
    script = <<~RUBY
      Integer.define_method(:to_ary) { raise "unexpected line conversion" }
      Symbol.define_method(:to_ary) { raise "unexpected event conversion" }
      Array.define_method(:first) { |*| raise "unexpected first" }
    RUBY
    expect(intact_after(script)).to eq("true")
  end

  it "rejects replaced negation without calling it during the checks" do
    %w[NilClass TrueClass FalseClass].each do |owner|
      script = "#{owner}.define_method(:!) { raise 'unexpected negation' }"
      expect(intact_after(script)).to eq("false"), script
    end
  end

  it "rejects a Symbol's proc as String#valid_encoding? where it is a delegate", if: RUBY_VERSION.to_f >= 4.1 do
    expect(intact_after("String.define_method(:valid_encoding?, &:empty?)")).to eq("false")
  end

  it "rejects a bound delegate's proc as String#valid_encoding?", if: RUBY_VERSION.to_f >= 4.1 do
    ['"x".method(:valid_encoding?)', '"\xFF".method(:valid_encoding?)', '"x".method(:ascii_only?)'].each do |bound|
      expect(intact_after("String.define_method(:valid_encoding?, &#{bound})")).to eq("false"), bound
    end
  end

  it "rejects an identity method replaced before the library loads" do
    script = <<~RUBY
      BasicObject.define_method(:equal?, &:to_s)
      String.alias_method(:valid_encoding?, :ascii_only?)
      require "rspec_lean/analyzer/core_methods"
      print RSpecLean::Analyzer::CoreMethods.intact?
    RUBY
    expect(isolated(script, "-W0")).to eq("false")
  end
end
