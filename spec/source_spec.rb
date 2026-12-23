# frozen_string_literal: true

require "spec_helper"
require_relative "fixtures/calculator"

RSpec.describe RSpecLean::Source::MethodResolver do
  subject(:resolver) { described_class.new }

  let(:reader) { RSpecLean::Source::SourceReader }

  %i[distance max absolute].each do |name|
    it "matches the method and both declarations for #{name}" do
      stub_const("CalculatorProofTest", Class.new)
      path, line = resolver.resolve(Calculator, name)
      file = reader.read(path)
      definition = RSpecLean::Parser::RubyParser.new(file.text, file.path).parse(line, name)
      expect(definition.location.start_line).to eq(line)
      names = definition.parameters.requireds.map(&:name)
      proofs = %w[rspec minitest].map { |adapter| proof(adapter, name, names) }
      proofs.each do |parsed|
        expect(parsed.method_name).to eq(name)
        expect(parsed.parameters.to_a).to eq(names.product(["Integer"]))
        expect(parsed.block_parameters).to eq(names)
        expect(parsed.body).to be_a(Prism::StatementsNode)
      end
    end
  end

  def proof(adapter, name, names)
    file = reader.read(File.join(__dir__, "fixtures", "#{adapter}_proofs.rb"))
    line = file.text.lines.index { |text| text.include?(":#{name},") } + 1
    RSpecLean::Parser::SpecificationParser.new(file.text, file.path).parse(line, method_parameters: names)
  end
end

RSpec.describe RSpecLean::Source::SourceReader do
  it "reports unreadable files" do
    expect do
      described_class.read("nonexistent-source.rb")
    end.to raise_error(RSpecLean::SpecificationError, /Cannot read/)
  end
end

RSpec.describe RSpecLean::Source::MethodResolver do
  subject(:resolver) { described_class.new }

  it "rejects native, missing, inherited and dynamically defined methods" do
    dynamic = Class.new(Calculator) do
      define_method(:dynamic) { raise "never run" }
      class_eval("def generated; end", __FILE__, __LINE__)
    end
    [[Integer, :abs], [dynamic, :unknown], [dynamic, :max], [dynamic, :dynamic], [dynamic, :generated]].each do |pair|
      expect { resolver.resolve(*pair) }.to raise_error(RSpecLean::SpecificationError)
    end
  end
end

RSpec.describe "Captured proof source" do
  def prove(_method, **_parameters, &body)
    body
  end

  it "uses the captured block location without calling the block" do
    body = prove :absolute, a: Integer do |a|
      raise "must never run" if a
    end
    path, line = body.source_location
    document = RSpecLean::Source::SourceReader.read(path)
    parser = RSpecLean::Parser::SpecificationParser.new(document.text, path)
    expect { parser.parse(line, method_parameters: [:a]) }
      .to raise_error(RSpecLean::SpecificationError, /unsupported call_node raise/)
  end
end

RSpec.describe RSpecLean::Source::MethodResolver, "source identity" do
  it "preserves errors from the source reader" do
    reader = double
    allow(reader).to receive(:read).and_raise(NoMethodError, "reader failed")

    expect { described_class.new(reader:).resolve(Calculator, :max) }
      .to raise_error(NoMethodError, /reader failed/)
  end

  it "reports a missing public instance method" do
    expect { described_class.new.resolve(Calculator, :missing) }
      .to raise_error(RSpecLean::SpecificationError, /Unknown public instance method Calculator#missing/)
  end

  it "rejects a string eval with the exact file, line and span of a real definition" do
    target = Class.new do
      def value = 1
    end
    _, line = target.instance_method(:value).source_location
    target.class_eval("      def value = 2", __FILE__, line)
    expect { described_class.new.resolve(target, :value) }.to raise_error(RSpecLean::SpecificationError)
  end

  it "rejects a same-line define_method replacement" do
    target = Class.new do
      def value = 1; define_method(:value) { 2 } # rubocop:disable Style/Semicolon
    end
    expect { described_class.new.resolve(target, :value) }.to raise_error(RSpecLean::SpecificationError)
  end
end

# Target fixtures for singleton and module_function resolution.
class SingletonSourceTarget
  def value(num) = num + 1
  def self.self_method(num) = num + 2

  class << self
    def eigen_method(num) = num + 3
    alias aliased_method eigen_method
  end
end

class SubSingletonTarget < SingletonSourceTarget; end

module ExtendedHelper
  def extended_method(num) = num + 1
end

class ExtendedSingletonTarget
  extend ExtendedHelper
end

module ModuleFunctionSourceTarget
  def self.self_mod(num) = num + 1

  class << self
    def eigen_mod(num) = num + 2
  end

  module_function def inline_mf(num) = num + 3 # rubocop:disable Style/AccessModifierDeclarations

  def named_mf(num) = num + 4
  module_function :named_mf

  module_function

  def block_mf(num) = num + 5

  private

  def after_private(num) = num + 6
end

RSpec.describe RSpecLean::Source::MethodResolver, "singleton and module_function" do
  subject(:resolver) { described_class.new }

  it "resolves def self.m, class << self, and all three module_function forms" do
    [[SingletonSourceTarget, :self_method], [SingletonSourceTarget, :eigen_method],
     [ModuleFunctionSourceTarget, :self_mod], [ModuleFunctionSourceTarget, :eigen_mod],
     [ModuleFunctionSourceTarget, :inline_mf], [ModuleFunctionSourceTarget, :named_mf],
     [ModuleFunctionSourceTarget, :block_mf]].each do |target, name|
      path, line = resolver.resolve(target, name, kind: :singleton)
      expect(path).to eq(__FILE__)
      expect(line).to be_positive
    end
  end
end

RSpec.describe RSpecLean::Source::MethodResolver, "invalid singleton sources" do
  subject(:resolver) { described_class.new }

  it "rejects inherited, extended, prepended, aliased, dynamic, private, and mismatched targets" do
    prepended = Class.new do
      def self.calc(num) = num + 1
      singleton_class.prepend(Module.new { def calc(num) = num + 99 })
    end
    dynamic = Class.new do
      define_singleton_method(:dyn) { |num| num + 1 }
      instance_eval("def evaled(num) = num + 1", __FILE__, __LINE__)
    end

    [[SingletonSourceTarget, :value, :singleton], [SingletonSourceTarget, :self_method, :instance],
     [SingletonSourceTarget, :aliased_method, :singleton], [SubSingletonTarget, :self_method, :singleton],
     [ExtendedSingletonTarget, :extended_method, :singleton], [ModuleFunctionSourceTarget, :after_private, :singleton],
     [ModuleFunctionSourceTarget, :inline_mf, :instance], [prepended, :calc, :singleton],
     [dynamic, :dyn, :singleton], [dynamic, :evaled, :singleton]].each do |target, name, kind|
      expect { resolver.resolve(target, name, kind:) }.to raise_error(RSpecLean::SpecificationError)
    end
  end
end
