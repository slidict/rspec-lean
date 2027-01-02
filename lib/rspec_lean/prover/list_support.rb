# frozen_string_literal: true

require_relative "../ir/theorem"

module RSpecLean
  module Prover
    # What Strategy adds for arrays of Integers, which Lean sees as `List Int`: the
    # Lean text of each array operation and the tactics for goals over lists. The
    # including class supplies `emit`, `name` and the theorem.
    module ListSupport
      # The tactics try several rewrites, so unused rules would fill the error output.
      QUIET = "set_option linter.unusedSimpArgs false\nset_option linter.unusedVariables false"
      # Ruby's Array#fetch(index, default): a negative index counts from the end.
      FETCH = <<~LEAN.chomp
        def rubyFetch (xs : List Int) (index default : Int) : Int :=
          if 0 ≤ (if index < 0 then index + (xs.length : Int) else index) then
            xs.getD (if index < 0 then index + (xs.length : Int) else index).toNat default
          else default
      LEAN
      # Rewrite rules that unfold one more element of an Array.
      CONS_LEMMAS = %w[List.filter_cons List.countP_cons List.sum_cons List.length_cons List.map_cons
                       List.reverse_cons List.cons_append List.sum_append List.length_append List.sum_reverse
                       List.mem_cons].freeze
      UNARY = {
        length: ->(arg) { "(Int.ofNat (List.length #{arg}))" },
        sum: ->(arg) { "(List.sum #{arg})" },
        empty?: ->(arg) { "(decide (#{arg} = ([] : List Int)))" },
        reverse: ->(arg) { "(List.reverse #{arg})" }
      }.freeze

      # A Prop that holds for every element. Bounds goals use it directly.
      EVERY = "(let items := %<list>s; ∀ (%<v>s : Int), %<v>s ∈ items → %<body>s)"
      # The block becomes a function of its parameter. A Boolean body is a Bool,
      # and the quantifiers of any? and all? go through `decide` to give one back.
      # Bind the receiver outside each quantifier: in [x].any? { |x| ... }, the
      # list refers to the outer x.
      ITERATIONS = {
        map: "(List.map (fun (%<v>s : Int) => %<body>s) %<list>s)",
        select: "(List.filter (fun (%<v>s : Int) => %<body>s) %<list>s)",
        reject: "(List.filter (fun (%<v>s : Int) => !%<body>s) %<list>s)",
        count: "(Int.ofNat (List.countP (fun (%<v>s : Int) => %<body>s) %<list>s))",
        any?: "(decide (let items := %<list>s; ∃ (%<v>s : Int), %<v>s ∈ items ∧ %<body>s))",
        all?: "(decide #{EVERY})"
      }.freeze

      private

      def list_unary(operator, arg) = UNARY.fetch(operator).call(arg)

      def emit_list(expr)
        case expr
        when IR::ArrayLiteral then "([#{expr.elements.map { |element| emit(element) }.join(', ')}] : List Int)"
        when IR::Send then send_call(expr)
        else iteration(expr)
        end
      end

      def send_call(expr)
        receiver = emit(expr.receiver)
        arguments = expr.arguments.map { |argument| emit(argument) }
        case expr.name
        when :include? then "(decide (#{arguments.first} ∈ #{receiver}))"
        when :fetch then "(rubyFetch #{receiver} #{arguments.join(' ')})"
        when :clamp then "(rubyClamp #{receiver} #{arguments.join(' ')})"
        when :between? then "(rubyBetween #{receiver} #{arguments.join(' ')})"
        else raise ArgumentError, "unsupported send #{expr.name.inspect}"
        end
      end

      def iteration(expr)
        format(ITERATIONS.fetch(expr.name), v: name(expr.parameter), body: emit(expr.body), list: emit(expr.receiver))
      end

      # Whether the theorem uses fetch, so its definition is part of the source.
      def fetch?
        @fetch ||= expressions.any? { |expr| contains?(expr) { |node| node.is_a?(IR::Send) && node.name == :fetch } }
      end

      def expressions
        [@theorem.target.body, *@theorem.bindings.flat_map { |binding| [binding.guard, binding.value] },
         *@theorem.obligations.flat_map { |item| [item.claim, item.guard] }, *@theorem.conditions].compact
      end

      # Whether expr or any expression inside it satisfies the block.
      def contains?(expr, &block)
        return true if yield(expr)

        expr.each_child { |child| return true if contains?(child, &block) }
        false
      end

      # A goal is over arrays when a parameter is an Array or any expression has an
      # Array value, such as a literal or a call that returns one.
      def lists?
        @lists ||= !list_parameters.empty? ||
                   expressions.any? { |expr| contains?(expr) { |node| node.type == IR::INTEGER_ARRAY } }
      end

      def list_parameters
        (@theorem.parameters + @theorem.target.parameters).select { |param| param.type == IR::INTEGER_ARRAY }
                                                          .uniq(&:name)
      end

      # Array goals need unfolding the definitions and, for iterations, induction on
      # one Array parameter. Every alternative closes the goal or fails, so a false
      # claim is never accepted and a missing proof is an error inside the proof.
      def list_tactics(item = nil)
        unfold = helper_unfold_names.join(", ")
        facts = item ? div_facts_for(item.guard, item.claim) : []
        prefix = facts.empty? ? "" : "#{facts.join('; ')}; "
        alternatives = ["omega", "(simp [#{unfold}]; done)", "(simp [#{unfold}] <;> omega; done)"]
        alternatives << "(simp [#{unfold}] <;> (first | omega | grind); done)" unless facts.empty?
        list_parameters.each { |param| alternatives.concat(induction(name(param.name), unfold)) }
        # Comparisons are Bool values in `decide`. Turn them back into Props first, so
        # an induction hypothesis states the arithmetic fact that omega can use.
        "#{prefix}(try simp only [decide_eq_true_eq] at *) <;> first\n    | #{alternatives.join("\n    | ")}"
      end

      def induction(variable, unfold)
        cons = [*unfold.split(", "), *CONS_LEMMAS].join(", ")
        [
          "(induction #{variable} with\n        | nil => simp [#{unfold}] <;> omega\n        | cons x t ih => " \
          "(try simp_all [#{unfold}]) <;> (try split) <;> (try simp_all) <;> omega)",
          "(induction #{variable} with\n        | nil => simp [#{unfold}] <;> omega\n        | cons x t ih => " \
          "(simp only [#{cons}] at *) <;> (repeat' split) <;> simp_all <;> omega)"
        ]
      end
    end
  end
end
