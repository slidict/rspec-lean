# frozen_string_literal: true

require_relative "../ir/theorem"

module RSpecLean
  module Prover
    # Lean definitions and division-property extraction for /, %, div, modulo,
    # clamp, between?, and even?/odd?.
    module DivisionSupport
      MAX_DIV_PAIRS = 24
      MAX_SUBST_NODES = 64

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

      # Collect `have := rubyDivSpec a b` facts for every division/modulo/even?/odd?
      # reachable from the given expressions (including inside subject calls and lets).
      def div_facts_for(*roots)
        return [] unless division?

        pairs = []
        subst = binding_substitutions(pairs)
        roots.compact.each { |root| collect_div_pairs(root, subst, [], pairs) }
        pairs.uniq.map { |dividend, divisor| "have := rubyDivSpec #{dividend} #{divisor}" }
      end

      def binding_substitutions(pairs)
        subst = {}
        @theorem.bindings.each do |binding|
          collect_div_pairs(binding.guard, subst, [], pairs) if binding.guard
          collect_div_pairs(binding.value, subst, [], pairs)
          inlined = substitute_ir(binding.value, subst)
          subst[binding.name] = inlined if ir_size(inlined) <= MAX_SUBST_NODES
        end
        subst
      end

      def collect_div_pairs(expr, subst, bound_locals, pairs)
        return if pairs.size >= MAX_DIV_PAIRS

        case expr
        when IR::Binary then collect_binary_div(expr, subst, bound_locals, pairs)
        when IR::Unary then collect_unary_div(expr, subst, bound_locals, pairs)
        when IR::Let then collect_let_div(expr, subst, bound_locals, pairs)
        when IR::Call then collect_call_div(expr, subst, bound_locals, pairs)
        when IR::Iteration then collect_iteration_div(expr, subst, bound_locals, pairs)
        else expr.each_child { |child| collect_div_pairs(child, subst, bound_locals, pairs) }
        end
      end

      def collect_binary_div(expr, subst, bound_locals, pairs)
        if %i[/ %].include?(expr.operator)
          record_div_pair(expr.left, expr.right, subst, bound_locals, pairs)
        end
        collect_div_pairs(expr.left, subst, bound_locals, pairs)
        collect_div_pairs(expr.right, subst, bound_locals, pairs)
      end

      def collect_unary_div(expr, subst, bound_locals, pairs)
        if %i[even? odd?].include?(expr.operator)
          record_div_pair(expr.argument, IR::Literal.new(2), subst, bound_locals, pairs)
        end
        collect_div_pairs(expr.argument, subst, bound_locals, pairs)
      end

      def collect_let_div(expr, subst, bound_locals, pairs)
        collect_div_pairs(expr.value, subst, bound_locals, pairs)
        inlined = substitute_ir(expr.value, subst)
        if ir_size(inlined) <= MAX_SUBST_NODES && !uses_any?(inlined, bound_locals)
          collect_div_pairs(expr.body, subst.merge(expr.name => inlined), bound_locals, pairs)
        else
          collect_div_pairs(expr.body, subst.except(expr.name), bound_locals | [expr.name], pairs)
        end
      end

      def collect_call_div(expr, subst, bound_locals, pairs)
        expr.arguments.each { |arg| collect_div_pairs(arg, subst, bound_locals, pairs) }
        args = expr.arguments.map { |arg| substitute_ir(arg, subst) }
        call_subst = @theorem.target.parameters.zip(args).to_h { |param, value| [param.name, value] }
        collect_div_pairs(@theorem.target.body, call_subst, bound_locals, pairs)
      end

      def collect_iteration_div(expr, subst, bound_locals, pairs)
        collect_div_pairs(expr.receiver, subst, bound_locals, pairs)
        collect_div_pairs(expr.body, subst.except(expr.parameter), bound_locals | [expr.parameter], pairs)
      end

      def record_div_pair(dividend, divisor, subst, bound_locals, pairs)
        return if pairs.size >= MAX_DIV_PAIRS

        left = substitute_ir(dividend, subst)
        right = substitute_ir(divisor, subst)
        return if uses_any?(left, bound_locals) || uses_any?(right, bound_locals)

        pairs << [emit(left), emit(right)]
      end

      def substitute_ir(expr, subst)
        return expr if subst.empty?

        case expr
        when IR::Variable then subst.fetch(expr.name, expr)
        when IR::Literal then expr
        when IR::Lift then expr.with(argument: substitute_ir(expr.argument, subst))
        when IR::Unary then expr.with(argument: substitute_ir(expr.argument, subst))
        when IR::Binary then expr.with(left: substitute_ir(expr.left, subst), right: substitute_ir(expr.right, subst))
        else substitute_compound_ir(expr, subst)
        end
      end

      def substitute_compound_ir(expr, subst)
        case expr
        when IR::Conditional
          expr.with(condition: substitute_ir(expr.condition, subst),
                    consequent: substitute_ir(expr.consequent, subst),
                    alternative: substitute_ir(expr.alternative, subst))
        when IR::Let
          expr.with(value: substitute_ir(expr.value, subst),
                    body: substitute_ir(expr.body, subst.except(expr.name)))
        when IR::Call then expr.with(arguments: expr.arguments.map { |arg| substitute_ir(arg, subst) })
        when IR::ArrayLiteral then expr.with(elements: expr.elements.map { |el| substitute_ir(el, subst) })
        when IR::Send
          expr.with(receiver: substitute_ir(expr.receiver, subst),
                    arguments: expr.arguments.map { |arg| substitute_ir(arg, subst) })
        when IR::Iteration
          expr.with(receiver: substitute_ir(expr.receiver, subst),
                    body: substitute_ir(expr.body, subst.except(expr.parameter)))
        else expr
        end
      end

      def uses_any?(expr, names)
        return false if names.empty?

        contains?(expr) { |node| node.is_a?(IR::Variable) && names.include?(node.name) }
      end

      def ir_size(expr)
        count = 1
        expr.each_child { |child| count += ir_size(child) }
        count
      end
    end
  end
end
