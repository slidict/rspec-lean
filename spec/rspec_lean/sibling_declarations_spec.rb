# frozen_string_literal: true

require "spec_helper"
require "minitest"
require "prism"
require_relative "../support/calculator"

# Files with several declarations: each one is analysed on its own body, and
# its siblings are never read as part of it. Analysis only, so no Lean runs.
module SiblingDeclarations
  ROOT = File.expand_path("../..", __dir__)
  FILES = {
    rspec: ["spec/fixtures/rspec_proofs.rb", "examples/spec/calculator_proof_spec.rb"],
    minitest: ["spec/fixtures/minitest_proofs.rb", "examples/test/calculator_proof_test.rb"]
  }.freeze

  # One Specification per declaration in the file, found by syntax alone.
  def specifications(path, syntax)
    calls = declaration_calls(Prism.parse_file(path).value)
    calls.sort_by { |call| call.location.start_offset }.map { |call| specification(call, path, syntax) }
  end

  def declaration_calls(root)
    found = []
    stack = [root]
    until stack.empty?
      node = stack.pop
      found << node if declaration?(node)
      stack.concat(node.compact_child_nodes)
    end
    found
  end

  def declaration?(node)
    node.is_a?(Prism::CallNode) && node.block && %i[prove assert_proof].include?(node.name)
  end

  def specification(call, path, syntax)
    args = call.arguments.arguments
    args = args.drop(1) if syntax == :minitest
    name = args.first.unescaped.to_sym
    RSpecLean::Specification.new(Calculator, name, integer_types(args.last), proc { raise "ran" }, syntax,
                                 [path, call.block.location.start_line])
  end

  def integer_types(hash)
    hash.elements.to_h { |pair| [pair.key.unescaped.to_sym, Integer] }
  end

  def analyse(spec)
    prover = Object.new.tap { |double| double.define_singleton_method(:run) { |_| raise "no proving here" } }
    RSpecLean::Verifier.new(prover:).analyze(spec)
  end
end

RSpec.describe "Declarations that share a file" do
  include SiblingDeclarations

  # The Minitest files are not loaded (they would autorun), so provide their class.
  before { stub_const("CalculatorProofTest", Class.new(Minitest::Test)) }

  SiblingDeclarations::FILES.each do |syntax, files|
    files.each do |file|
      path = File.join(SiblingDeclarations::ROOT, file)

      it "analyses every #{syntax} declaration in #{file} on its own" do
        specs = specifications(path, syntax)
        expect(specs.size).to be >= 5

        theorems = specs.map { |spec| analyse(spec) }
        expect(theorems.map { |theorem| theorem.target.name }).to eq(specs.map(&:method_name))
      end
    end
  end

  it "keeps a sibling's own error out of the analysed declaration" do
    path = File.join(SiblingDeclarations::ROOT, "spec/fixtures/rspec_proofs.rb")
    first = specifications(path, :rspec).first

    expect { analyse(first) }.not_to raise_error
  end
end

RSpec.describe "Declarations that share a file, with a custom subject" do
  include SiblingDeclarations

  it "still rejects a custom subject around several declarations" do
    Tempfile.create(["proofs", ".rb"]) do |file|
      file.write(<<~RUBY)
        RSpec.describe Calculator do
          subject { Calculator.new }
          prove :add, a: Integer, b: Integer do |a, b|
            expect(subject.add(a, b)).to eq(a + b)
          end
          prove :increment, a: Integer do |a|
            expect(subject.increment(a)).to eq(a + 1)
          end
        end
      RUBY
      file.flush
      specs = specifications(file.path, :rspec)
      expect { analyse(specs.first) }.to raise_error(RSpecLean::SpecificationError, /custom subjects/)
    end
  end
end

RSpec.describe "Declarations with unrelated sibling examples" do
  include SiblingDeclarations

  it "ignores tagged examples and unsupported sibling proof bodies" do
    Tempfile.create(["proofs", ".rb"]) do |file|
      file.write(<<~RUBY)
        RSpec.describe Calculator do
          it "configures another object", slow: true do
            helper.configure
          end
          prove :increment, a: Integer do |a|
            expect(subject.increment(a)).to eq(a + 1)
          end
          prove :add, a: Integer, b: Integer do |a, b|
            allow(subject).to receive(:add)
          end
        end
      RUBY
      file.flush
      first, sibling = specifications(file.path, :rspec)
      expect(analyse(first).target.name).to eq(:increment)
      expect { analyse(sibling) }.to raise_error(RSpecLean::SpecificationError, /unsupported/)
    end
  end
end

RSpec.describe "Minitest declarations with unrelated siblings" do
  include SiblingDeclarations

  it "ignores hook calls in other tests and in sibling proof blocks" do
    Tempfile.create(["proofs", ".rb"]) do |file|
      file.write(<<~RUBY)
        class CalculatorProofTest < Minitest::Test
          def test_increment
            assert_proof Calculator, :increment, a: Integer do |a|
              assert_equal(a + 1, Calculator.new.increment(a))
            end
            assert_proof Calculator, :add, a: Integer, b: Integer do |a, b|
              stub(:helper)
            end
          end

          def test_with_mock
            stub(:helper)
          end
        end
      RUBY
      file.flush
      stub_const("CalculatorProofTest", Class.new(Minitest::Test))
      first, sibling = specifications(file.path, :minitest)
      expect(analyse(first).target.name).to eq(:increment)
      expect { analyse(sibling) }.to raise_error(RSpecLean::SpecificationError, /unsupported/)
    end
  end
end
