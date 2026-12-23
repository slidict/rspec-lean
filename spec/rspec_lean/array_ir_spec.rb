# frozen_string_literal: true

# Each group lists every array construct once, so groups are long.
# rubocop:disable Metrics/BlockLength

require "rbconfig"
require "rspec_lean"
require "rspec_lean/generator/theorem_generator"
require "rspec_lean/prover/strategy"
require_relative "../support/calculator"

RSpec.shared_context "array IR" do
  let(:ir) { RSpecLean::IR }
  let(:xs) { ir::Variable.new(:xs, :integer_array) }
  let(:n) { ir::Variable.new(:n, :integer) }
  let(:zero) { ir::Literal.new(0) }
  let(:params) { [ir::Parameter.new(:xs, :integer_array), ir::Parameter.new(:n, :integer)] }

  def binary(operator, left, right) = ir::Binary.new(operator, left, right)
  def unary(operator, argument) = ir::Unary.new(operator, argument)
  def iteration(name, body, receiver: xs, parameter: :x) = ir::Iteration.new(name, receiver, parameter, body)

  def theorem(body, claim: nil)
    target = ir::Function.new(:subject_method, params, body)
    call = ir::Call.new(:subject_method, [xs, n], body.type)
    claim ||= body.type == :boolean ? call : binary(:==, call, call)
    ir::Theorem.new(target, params, [], [ir::Obligation.new(claim)])
  end
end

RSpec.describe RSpecLean::IR, "array types" do
  include_context "array IR"

  it "maps [Integer] to the array type and any other element type to unsupported" do
    expect(ir.type_for([Integer])).to eq(:integer_array)
    expect(ir.type_for(Integer)).to eq(:integer)
    [[String], [Integer, Integer], [], [[Integer]], String].each do |klass|
      expect(ir.type_for(klass)).to be_a(ir::Unsupported)
    end
    expect(ir.type_for([String]).ruby_class).to eq(Array)
  end

  it "does not delegate the Integer identity check to the element class" do
    other = Class.new
    def other.equal?(_type) = true

    expect(ir.type_for([other])).to be_a(ir::Unsupported)
  end

  it "keeps the signatures of validated expressions immutable" do
    expect(ir::SENDS.values).to all(be_frozen)
    expect(ir::SENDS.values.map(&:first)).to all(be_frozen)
    expect(ir::ITERATIONS.values).to all(be_frozen)
  end

  it "types every array operation" do
    expect(unary(:length, xs).type).to eq(:integer)
    expect(unary(:sum, xs).type).to eq(:integer)
    expect(unary(:empty?, xs).type).to eq(:boolean)
    expect(unary(:reverse, xs).type).to eq(:integer_array)
    expect(binary(:+, xs, xs).type).to eq(:integer_array)
    expect(binary(:+, n, n).type).to eq(:integer)
    expect(binary(:==, xs, xs).type).to eq(:boolean)
    expect(ir::ArrayLiteral.new([n, zero]).type).to eq(:integer_array)
    expect(ir::ArrayLiteral.new([]).type).to eq(:integer_array)
    expect(ir::Send.new(:include?, xs, [n]).type).to eq(:boolean)
    expect(ir::Send.new(:fetch, xs, [n, zero]).type).to eq(:integer)
    expect(iteration(:map, binary(:+, ir::Variable.new(:x, :integer), n)).type).to eq(:integer_array)
    expect(iteration(:count, binary(:>, ir::Variable.new(:x, :integer), n)).type).to eq(:integer)
    expect(iteration(:any?, binary(:>, ir::Variable.new(:x, :integer), n)).type).to eq(:boolean)
  end

  it "rejects operands of the wrong type" do
    x = ir::Variable.new(:x, :integer)
    bad = [
      -> { unary(:length, n) }, -> { unary(:abs, xs) }, -> { unary(:reverse, zero) },
      -> { binary(:+, xs, n) }, -> { binary(:+, n, xs) }, -> { binary(:==, xs, n) }, -> { binary(:<, xs, xs) },
      -> { binary(:-, xs, xs) }, -> { binary(:*, xs, xs) }, -> { ir::ArrayLiteral.new([xs]) },
      -> { ir::Send.new(:include?, n, [n]) }, -> { ir::Send.new(:include?, xs, [xs]) },
      -> { ir::Send.new(:fetch, xs, [n]) }, -> { ir::Send.new(:first, xs, []) },
      -> { iteration(:map, binary(:>, x, n)) }, -> { iteration(:select, binary(:+, x, n)) },
      -> { iteration(:each, x) }, -> { iteration(:map, x, receiver: n) }
    ]
    bad.each { |build| expect(&build).to raise_error(RSpecLean::SpecificationError) }
  end

  it "scopes the block parameter to the body" do
    x = ir::Variable.new(:x, :integer)
    inside = theorem(iteration(:map, binary(:+, x, n)))
    expect(inside.target.body.body).to eq(binary(:+, x, n))
    leaked = -> { ir::Function.new(:f, params, binary(:+, ir::Unary.new(:sum, iteration(:map, x)), x)) }
    expect(&leaked).to raise_error(RSpecLean::SpecificationError, /unbound/)
    shadow = ir::Function.new(:f, params,
                              iteration(:map, binary(:+, ir::Variable.new(:n, :integer), zero), parameter: :n))
    expect(shadow.body.parameter).to eq(:n)
    expect { ir::Function.new(:f, [ir::Parameter.new(:xs, :integer_array)], iteration(:map, x, parameter: :y)) }
      .to raise_error(RSpecLean::SpecificationError, /unbound/)
  end

  it "checks scope and rejects calls inside array elements and arguments" do
    missing = ir::Variable.new(:missing, :integer)
    mistyped = ir::Variable.new(:xs, :integer)
    recursive = ir::Call.new(:f, [xs, n], :integer)
    [missing, mistyped, recursive].each do |item|
      bodies = [ir::ArrayLiteral.new([item]), ir::Send.new(:include?, xs, [item]), ir::Send.new(:fetch, xs, [n, item])]
      bodies.each do |body|
        expect { ir::Function.new(:f, params, body) }.to raise_error(RSpecLean::SpecificationError)
      end
    end
  end

  it "compares nodes structurally" do
    expect(iteration(:map, zero)).to eq(iteration(:map, zero))
    expect(iteration(:map, zero)).not_to eq(iteration(:select, binary(:>, zero, zero)))
    expect(iteration(:map, zero, parameter: :y)).not_to eq(iteration(:map, zero))
  end
end

RSpec.describe RSpecLean::Generator::TheoremGenerator, "arrays" do
  include_context "array IR"

  def generate(body, claim: nil) = described_class.new.generate(theorem(body, claim:))

  it "writes the Lean operation for each Ruby operation" do
    x = ir::Variable.new(:x, :integer)
    positive = binary(:>, x, zero)
    {
      iteration(:map, binary(:*, x, n)) => "arrayMap", iteration(:select, positive) => "arraySelect",
      iteration(:reject, positive) => "arrayReject", iteration(:count, positive) => "arrayCount",
      iteration(:any?, positive) => "arrayAny", iteration(:all?, positive) => "arrayAll",
      unary(:length, xs) => "arrayLength", unary(:sum, xs) => "arraySum", unary(:empty?, xs) => "arrayEmpty",
      unary(:reverse, xs) => "arrayReverse", binary(:+, xs, xs) => "arrayConcat",
      binary(:==, xs, xs) => "arrayEqual", binary(:!=, xs, xs) => "arrayUnequal",
      ir::Send.new(:include?, xs, [n]) => "arrayInclude", ir::Send.new(:fetch, xs, [n, zero]) => "arrayFetch"
    }.each do |body, name|
      expect(generate(body)).to include("RSpecLean.Ruby.#{name}"), name
    end
  end

  it "types array parameters and results as List Int and keeps integer addition apart" do
    source = generate(binary(:+, xs, ir::ArrayLiteral.new([n, zero])))
    expect(source).to include("(v0 : List Int) (v1 : Int) : List Int", "([v1, (0 : Int)] : List Int)")
    expect(generate(binary(:+, n, zero))).to include("RSpecLean.Ruby.add")
  end

  it "binds the block parameter as a function argument" do
    nested = iteration(:map, binary(:+, ir::Variable.new(:x, :integer), n))
    expect(generate(nested)).to match(/arrayMap v0 \(fun l0 => \(RSpecLean.Ruby.add l0 v1\)\)/)
  end
end

RSpec.describe RSpecLean::Prover::Strategy, "arrays" do
  include_context "array IR"

  let(:x) { ir::Variable.new(:x, :integer) }

  def source(body, claim: nil, guard: nil)
    built = theorem(body, claim:)
    built = built.with(obligations: [built.obligations.first.with(guard:)]) if guard
    described_class.new(built).source
  end

  it "declares arrays as List Int and tries induction on every array parameter" do
    lean = source(iteration(:map, binary(:+, x, n)))
    expect(lean).to include("List Int", "List.map (fun (", "induction ", "omega")
    expect(lean.scan("induction ").size).to eq(2)
    expect(lean).not_to include("rubyFetch")
  end

  it "defines fetch only when it is used and follows Ruby's negative indexes" do
    expect(source(ir::Send.new(:fetch, xs, [n, zero]))).to include("def rubyFetch", "index + (xs.length : Int)")
    expect(source(unary(:sum, xs))).not_to include("rubyFetch")
  end

  it "keeps the receiver outside the scope of a shadowing quantifier" do
    list = ir::ArrayLiteral.new([n])
    %i[any? all?].each do |op|
      lean = source(iteration(op, binary(:==, n, zero), receiver: list, parameter: :n))
      expect(lean).to match(/let items := \(\[(\w+)\] : List Int\); [∃∀] \(\1 : Int\), \1 ∈ items/)
    end
  end

  it "requires audited index bounds for calls, guards and bindings" do
    fetch = ir::Send.new(:fetch, xs, [n, zero])
    built = theorem(fetch)
    guarded = built.obligations.first.with(guard: binary(:==, fetch, zero))
    result = built.with(bindings: [ir::Binding.new(:value, fetch)], obligations: [guarded])
    lean = described_class.new(result).source
    expect(lean).to include("def subjectBounds", "#{RbConfig::LIMITS.fetch('LONG_MIN')} ≤ i",
                            "i ≤ #{RbConfig::LIMITS.fetch('LONG_MAX')}")
    expect(lean.scan(/^#print axioms (bounds\d+)$/).flatten).to eq(%w[bounds0 bounds1 bounds2])
    expect(lean.lines.grep(/^theorem bounds2/).first).to include("→", "(subjectBounds ")
  end

  it "requires index bounds for branch conditions under their enclosing guard" do
    fetch = ir::Send.new(:fetch, xs, [n, zero])
    outer = binary(:>, n, zero)
    condition = binary(:"&&", outer, binary(:==, fetch, zero))
    lean = described_class.new(theorem(unary(:sum, xs)).with(conditions: [condition])).source
    expect(lean).to include("def rubyFetch")
    goal = lean.lines.grep(/^theorem bounds0/).first
    lower = "#{RbConfig::LIMITS.fetch('LONG_MIN')} ≤ i"
    expect(goal).to include("→", lower)
    expect(goal.index("→")).to be < goal.rindex(lower)
  end

  it "keeps integer-only theorems on the original tactic text" do
    integer = RSpecLean::IR::Function.new(:f, [params.last], binary(:+, n, zero))
    call = ir::Call.new(:f, [n], :integer)
    plain = ir::Theorem.new(integer, [params.last], [], [ir::Obligation.new(binary(:==, call, call))])
    lean = described_class.new(plain).source
    expect(lean).to include("simp only [subject]", "omega").and(satisfy { |text| !text.include?("induction") })
  end

  it "writes array witnesses for guards of array parameters" do
    guard = binary(:>, unary(:length, xs), zero)
    lean = source(unary(:sum, xs), claim: binary(:==, ir::Call.new(:subject_method, [xs, n], :integer), zero),
                                   guard: binary(:"&&", guard, binary(:>, n, zero)))
    witnesses = lean.scan(/refine ⟨(.+), \?_⟩/).flatten
    expect(witnesses.size).to eq(9)
    expect(witnesses).to include("([1] : List Int), 1", "([] : List Int), 0", "([-1, 0, 1] : List Int), -1")
  end

  it "encodes the block parameter like any other name" do
    hostile = iteration(:map, ir::Variable.new(:"x\naxiom bad : False", :integer), parameter: :"x\naxiom bad : False")
    expect(source(hostile)).not_to include("axiom bad")
  end
end

RSpec.describe RSpecLean::Dsl::Specification, "array types" do
  def build(types)
    described_class.build(target: Calculator, method_name: :add, parameters: types, body: ->(a, b) { a + b },
                          syntax: :rspec, location: [__FILE__, __LINE__])
  end

  it "accepts a one-element array of a class as an array type and freezes its copy" do
    types = { a: [Integer], b: Integer }
    spec = build(types)
    expect(spec.parameters).to eq(a: [Integer], b: Integer)
    expect(spec.parameters[:a]).to be_frozen
    types[:a] << String
    expect(spec.parameters[:a]).to eq([Integer])
  end

  it "copies the array type even for directly constructed specifications" do
    types = { xs: [Integer] }
    spec = RSpecLean::Specification.new(Calculator, :example, types, proc {}, :rspec, [__FILE__, __LINE__])
    types[:xs].clear
    expect(spec.parameters[:xs]).to eq([Integer]).and be_frozen
  end

  it "rejects other array shapes" do
    [[], [Integer, Integer], [Integer, nil], [Integer, false], [:integer], [[Integer]], [1]].each do |shape|
      expect { build(a: shape, b: Integer) }.to raise_error(RSpecLean::SpecificationError, /one-element Array/)
    end
  end

  it "reports other element types as unsupported before calling the verifier" do
    previous = RSpecLean.configuration.verifier
    calls = []
    RSpecLean.configuration.verifier = ->(spec) { (calls << spec) && RSpecLean::Result.proved }
    expect(RSpecLean.verify(build(a: [String], b: Integer))).to be_unsupported
    expect(calls).to be_empty
    expect(RSpecLean.verify(build(a: [Integer], b: Integer))).to be_proved
    expect(calls.size).to eq(1)
  ensure
    RSpecLean.configuration.verifier = previous
  end
end

RSpec.describe RSpecLean::Analyzer::CoreMethods, "arrays" do
  def intact_after(script, before_loading: "")
    code = <<~RUBY
      #{before_loading}
      $LOAD_PATH.unshift(#{File.expand_path('../../lib', __dir__).inspect})
      require "rspec_lean"
      #{script}
      begin
        print RSpecLean::Analyzer::CoreMethods.intact?
      rescue Exception # a replaced method may also break the check itself, which refuses just as well
        print "refused"
      end
    RUBY
    IO.popen([RbConfig.ruby, "-e", code], err: File::NULL, &:read)
  end

  it "accepts the core Array methods" do
    expect(intact_after("")).to eq("true")
  end

  it "refuses a replaced Array method" do
    %w[sum fetch map select reject count any? all? include? reverse length size empty? + ==].each do |name|
      script = "class Array; def #{name}(*) = raise; end"
      expect(intact_after(script)).to eq("false").or(eq("refused")), name
    end
  end

  it "refuses an Array#all? that always answers true, replaced before or after loading" do
    expect(intact_after("class Array; def all?(*) = true; end")).to eq("false")
    expect(intact_after("", before_loading: "class Array; def all?(*) = true; end")).to eq("false")
  end

  it "refuses an alias of a native method captured as all? at load time" do
    expect(intact_after("", before_loading: "class Array; alias_method :all?, :any?; end")).to eq("false")
  end

  it "refuses an aliased Array method" do
    expect(intact_after("class Array; alias_method :sum, :length; end")).to eq("false")
    expect(intact_after("class Array; def fetch(*) = 1; end")).to eq("false")
  end
end
# rubocop:enable Metrics/BlockLength
