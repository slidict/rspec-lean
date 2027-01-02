# frozen_string_literal: true

require_relative "../ir/theorem"

module RSpecLean
  module Prover
    # Lean definitions and division-property extraction for /, %, div, modulo,
    # clamp, between?, and even?/odd?.
    module DivisionSupport
      CLAMP = <<~LEAN.chomp
        def rubyClamp (x lo hi : Int) : Int :=
          if x < lo then lo else if x > hi then hi else x
      LEAN

      BETWEEN = <<~LEAN.chomp
        def rubyBetween (x lo hi : Int) : Bool :=
          decide (lo ≤ x ∧ x ≤ hi)
      LEAN

      # Floor-division properties matching Ruby's Integer#/ and Integer#%.
      # Written as a single term proof (no top-level `:= by`) so ProofSpans
      # never treats it as a user proof obligation.
      DIV_SPEC = <<~LEAN.chomp
        private theorem rubyDivSpec (a b : Int) :
            b * Int.fdiv a b + Int.fmod a b = a ∧
            (0 < b → 0 ≤ Int.fmod a b ∧ Int.fmod a b < b) ∧
            (b < 0 → b < Int.fmod a b ∧ Int.fmod a b ≤ 0) ∧
            (0 ≤ a → 0 ≤ b → 0 ≤ Int.fdiv a b) :=
          ⟨Int.mul_fdiv_add_fmod a b,
           fun h => ⟨Int.fmod_nonneg_of_pos a h, Int.fmod_lt_of_pos a h⟩,
           fun h => by
             have h2 := Int.fmod_eq_emod (a := a) (b := b)
             have h3 : 0 ≤ a % b := Int.emod_nonneg a (by omega)
             have h4 : a % b < -b := by have := Int.emod_lt a (by omega : b ≠ 0); omega
             rw [h2]; split
             · rename_i hor; cases hor with | inl _ => omega | inr hd => have := Int.emod_eq_zero_of_dvd hd; omega
             · rename_i hnot; have : a % b ≠ 0 := fun hz => hnot (Or.inr (Int.dvd_of_emod_eq_zero hz)); omega,
           fun ha hb => Int.fdiv_nonneg ha hb⟩
      LEAN

      private

      def division_op?
        @division_op ||= expressions.any? do |expr|
          contains?(expr) { |node| node.is_a?(IR::Binary) && %i[/ %].include?(node.operator) }
        end
      end

      def division?
        @division ||= division_op? || expressions.any? do |expr|
          contains?(expr) { |node| node.is_a?(IR::Unary) && %i[even? odd?].include?(node.operator) }
        end
      end

      def clamp?
        @clamp ||= expressions.any? { |expr| contains?(expr) { |node| node.is_a?(IR::Send) && node.name == :clamp } }
      end

      def between?
        @between ||= expressions.any? do |expr|
          contains?(expr) { |node| node.is_a?(IR::Send) && node.name == :between? }
        end
      end

      def helper_definitions
        [
          (ListSupport::FETCH if fetch?),
          (CLAMP if clamp?),
          (BETWEEN if between?),
          (DIV_SPEC if division?)
        ].compact.join("\n")
      end

      def helper_unfold_names(include_subject: true)
        names = []
        names << "subject" if include_subject
        names << "rubyFetch" if fetch?
        names << "rubyClamp" if clamp?
        names << "rubyBetween" if between?
        names
      end

      # Facts precede the goal's let bindings. Keep the lexical scope of
      # each division in the proof term itself instead of expanding locals
      # (which can grow exponentially) or dropping facts after a size limit.
      def div_facts_for(*roots)
        return [] unless division?

        facts = roots.compact.flat_map { |root| division_facts(root) }
        @theorem.bindings.reverse_each do |binding|
          facts = binding_facts(binding, facts)
        end
        facts.uniq.map { |fact| "have := #{fact}" }
      end

      def binding_facts(binding, facts)
        guard = binding.guard ? division_facts(binding.guard) : []
        guard + division_facts(binding.value) + bind_facts(facts, binding)
      end

      def division_facts(expr)
        case expr
        when IR::Let
          division_facts(expr.value) + bind_facts(division_facts(expr.body), expr)
        when IR::Iteration
          division_facts(expr.receiver) + iteration_facts(expr)
        when IR::Call
          child_facts(expr) + call_facts(expr)
        else
          child_facts(expr) + operation_facts(expr)
        end
      end

      def child_facts(expr)
        facts = []
        expr.each_child { |child| facts.concat(division_facts(child)) }
        facts
      end

      def operation_facts(expr)
        if expr.is_a?(IR::Binary) && %i[/ %].include?(expr.operator)
          ["rubyDivSpec #{emit(expr.left)} #{emit(expr.right)}"]
        elsif expr.is_a?(IR::Unary) && %i[even? odd?].include?(expr.operator)
          ["rubyDivSpec #{emit(expr.argument)} (2 : Int)"]
        else
          []
        end
      end

      def bind_facts(facts, binding)
        local = name(binding.name)
        reference = /\b#{local}\b/
        facts.map do |fact|
          next fact unless reference.match?(fact)

          "(let #{local} := #{emit(binding.value)}; #{fact})"
        end
      end

      def iteration_facts(expr)
        local = name(expr.parameter)
        division_facts(expr.body).map do |fact|
          fact.match?(/\b#{local}\b/) ? "(fun (#{local} : Int) => #{fact})" : fact
        end
      end

      # Apply the parameters simultaneously so reordered arguments and
      # parameters shadowed by locals keep their original meanings.
      def call_facts(expr)
        target = @theorem.target
        facts = division_facts(target.body)
        return facts if facts.empty?

        args = expr.arguments.map { |arg| emit(arg) }
        return facts if args == target.parameters.map { |param| name(param.name) }

        facts.map { |fact| "((fun #{parameters(target)} => #{fact}) #{args.join(' ')})" }
      end
    end
  end
end
