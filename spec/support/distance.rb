# frozen_string_literal: true

# The distance function and its symmetry claim, as IR for the prover specs.
RSpec.shared_context "distance" do
  let(:ir) { RSpecLean::IR }
  let(:params) { %i[a b].map { |name| ir::Parameter.new(name:, type: :integer) } }
  let(:a) { ir::Variable.new(name: :a, type: :integer) }
  let(:b) { a.with(name: :b) }
  let(:difference) { binary(:-, a, b) }
  let(:absolute) { ir::Unary.new(operator: :abs, argument: difference) }
  let(:body) { absolute }
  let(:target) { ir::Function.new(name: :distance, parameters: params, body:) }
  let(:call) { ir::Call.new(name: :distance, arguments: [a, b], type: :integer) }
  let(:claim) { binary(:==, call, call.with(arguments: [b, a])) }
  let(:item) { ir::Obligation.new(claim:) }
  let(:theorem) { ir::Theorem.new(target:, parameters: params, bindings: [], obligations: [item]) }
  let(:wrong) do
    ir::Conditional.new(condition: binary(:>, difference, ir::Literal.new(value: 100)),
                        consequent: binary(:+, difference, ir::Literal.new(value: 1)), alternative: absolute)
  end

  def binary(operator, left, right)
    ir::Binary.new(operator:, left:, right:)
  end
end
