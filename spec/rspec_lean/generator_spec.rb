# frozen_string_literal: true

require "open3"
require "rspec_lean/generator/theorem_generator"

RSpec.shared_context "typed distance" do
  let(:ir) { RSpecLean::IR }
  let(:params) { %i[a b].map { |name| ir::Parameter.new(name, :integer) } }
  let(:a) { ir::Variable.new(:a, :integer) }
  let(:b) { ir::Variable.new(:b, :integer) }
  let(:body) { ir::Unary.new(:abs, ir::Binary.new(:-, a, b)) }
  let(:target) { ir::Function.new(:distance, params, body) }
  let(:call) { ir::Call.new(:distance, [a, b], :integer) }
  let(:swap) { call.with(arguments: [b, a]) }
  let(:symmetry) { ir::Obligation.new(claim: ir::Binary.new(:==, call, swap)) }
  let(:zero) { ir::Literal.new(0) }
  let(:guard) { ir::Binary.new(:>=, a, b) }
  let(:guarded) { ir::Obligation.new(claim: ir::Binary.new(:==, call, body.argument), guard:) }
  let(:result) { ir::Variable.new(:obligation0, :integer) }
  let(:bindings) { [ir::Binding.new(result.name, call)] }
  let(:nonnegative) { ir::Obligation.new(claim: ir::Binary.new(:>=, result, zero)) }
  let(:distance) { ir::Theorem.new(target, params, [], [symmetry]) }
  let(:multiple) do
    bound = guarded.with(claim: guarded.claim.with(left: result))
    ir::Theorem.new(target, params, bindings, [nonnegative, bound])
  end
end

RSpec.describe RSpecLean::Generator::TheoremGenerator do
  include_context "typed distance"

  it "requires a witness even for a contradictory guard" do
    impossible = ir::Binary.new(:"&&", guard, ir::Unary.new(:!, guard))
    theorem = distance.with(obligations: [guarded.with(guard: impossible)])
    source = described_class.new.generate(theorem)
    expect(source).to include("RSpecLean.Ruby.reachable", "specification : Prop := obligation0 ∧ obligation1")
  end

  it "keeps Lean fixtures on LF line endings at checkout" do
    attributes = File.read(File.expand_path("../../.gitattributes", __dir__))
    expect(attributes.lines.map(&:chomp)).to include("*.lean text eol=lf")
  end
end

RSpec.describe RSpecLean::Generator::TheoremGenerator do
  include_context "typed distance"

  %i[distance guarded multiple].each do |name|
    it "matches the #{name} statement file" do
      theorem = name == :guarded ? distance.with(obligations: [guarded]) : public_send(name)
      source = described_class.new.generate(theorem)
      file = File.expand_path("../fixtures/lean/#{name}.lean", __dir__)
      expect(source).to eq(File.read(file))
    end
  end

  it "checks every statement with Lean offline" do
    paths = ENV.fetch("PATH").split(File::PATH_SEPARATOR)
    skip "Lean is not on PATH" unless paths.any? { |dir| File.executable?(File.join(dir, "lean")) }

    check_lake("build")
    Dir[File.expand_path("../fixtures/lean/*.lean", __dir__)].each do |file|
      check_lake("env", "lean", file)
    end
  end

  def check_lake(*args)
    output, status = Open3.capture2e("lake", *args, chdir: File.expand_path("../..", __dir__))
    expect(status).to be_success, output
  end
end

RSpec.describe RSpecLean::Generator::TheoremGenerator do
  include_context "typed distance"

  it "separates reserved names, target, shadowed locals and parameters" do
    variable = a.with(name: :let)
    local = ir::Let.new(:let, variable, ir::Binary.new(:+, variable, b))
    function = target.with(name: :let, parameters: [params.first.with(name: :let), params.last], body: local)
    text = RSpecLean::Generator::FunctionGenerator.new.generate(function)
    expect(text).to include("fn_let (v0 : Int)", "binding v0 (fun l0 => (RSpecLean.Ruby.add l0 v1)")
  end

  it "rejects unknown expression nodes" do
    unknown = Data.define(:type, :location) do
      include RSpecLean::IR::Expression

      def validate = nil
    end
    expect { RSpecLean::Generator::ExpressionGenerator.new.generate(unknown.new(:integer)) }
      .to raise_error(RSpecLean::SpecificationError, /unsupported IR expression/)
  end

  it "encodes unsafe names without collisions or code injection" do
    names = %I[a? x_613f a\n#exit «]
    identifiers = names.map { |name| RSpecLean::Generator::ExpressionGenerator.identifier(target.with(name:)) }
    expect(identifiers.uniq.size).to eq(names.size)
    expect(identifiers).to all(match(/\Afn_\w+\z/))
  end
end

RSpec.describe RSpecLean::Generator::TheoremGenerator do
  include_context "typed distance"

  it "preserves deferred branches and short circuit evaluation" do
    condition = ir::Binary.new(:"&&", guard, ir::Unary.new(:!, guard))
    branch = ir::Conditional.new(condition, a, b)
    text = described_class.new.generate(distance.with(target: target.with(body: branch)))
    expect(text).to include("choose (RSpecLean.Ruby.logicalAnd", "(fun _ => (RSpecLean.Ruby.logicalNot",
                            "(fun _ => v0) (fun _ => v1)")
  end

  it "rejects unsupported types even on unused parameters" do
    extra = ir::Parameter.new(:extra, ir::Unsupported.new(String))
    function = target.with(parameters: params + [extra])
    expect { RSpecLean::Generator::FunctionGenerator.new.generate(function) }
      .to raise_error(RSpecLean::SpecificationError, /unsupported Lean type/)
  end

  it "rejects malformed input and out of scope expressions" do
    expect { described_class.new.generate("bad") }.to raise_error(RSpecLean::SpecificationError, /IR theorem/)
    expect { RSpecLean::Generator::ExpressionGenerator.new.generate(a) }
      .to raise_error(RSpecLean::SpecificationError, /unbound/)
  end
end
