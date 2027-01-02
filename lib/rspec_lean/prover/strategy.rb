# frozen_string_literal: true

require_relative "../generator/expression_generator"
require_relative "list_support"
require_relative "division_support"
require_relative "counterexample_proof"
require_relative "fetch_bounds"
require_relative "proof_spans"

module RSpecLean
  module Prover
    # Try every combination of candidates while there are few. Otherwise try all
    # small tuples and, for longer signatures, vary each ternary digit of the
    # parameter positions so that later parameters also get mixed values.
    module GuardWitnesses
      VALUES = [0, 1, -1].freeze
      # Most combinations tried exhaustively, and most String/Integer candidates considered.
      MAX_COMBINATIONS = 64
      MAX_STRINGS = 21
      MAX_INTEGERS = 9
      # An Array parameter takes the array that stands for each of the three values:
      # empty, one element, and three elements with a zero and a repeated sign.
      ARRAYS = { 0 => "([] : List Int)", 1 => "([1] : List Int)", -1 => "([-1, 0, 1] : List Int)" }.freeze

      def self.assignments(count)
        return VALUES.repeated_permutation(count) if count <= VALUES.size

        uniform = VALUES.map { |value| [value] * count }
        (uniform + mixed_assignments(count)).uniq
      end

      # Argument tuples for the parameters. `sources` are the expressions whose
      # String literals may decide the guard, the guard itself first.
      def self.tuples(parameters, sources)
        strings = strings(sources)
        integers = integers(sources.first)
        options = parameters.map { |param| options(param.type, strings, integers) }
        return combinations(options) if few?(options)

        # Integer literals in the guard must not displace the combinations that
        # the small integers alone would still cover exhaustively.
        small = parameters.map { |param| options(param.type, strings) }
        (few?(small) ? combinations(small) : []) | grouped_tuples(parameters, strings, integers)
      end

      def self.few?(options) = options.map(&:size).inject(:*) <= MAX_COMBINATIONS
      private_class_method :few?

      def self.combinations(options) = options.first.product(*options.drop(1))
      private_class_method :combinations

      def self.grouped_tuples(parameters, strings, integers)
        string_pairs = strings.drop(1).each_slice(2).to_a
        int_pairs = integers.drop(1).each_slice(2).to_a
        string_pairs.product(int_pairs).flat_map do |spair, ipair|
          str_choices = [strings.first, *spair]
          int_choices = [integers.first, *ipair]
          assignments(parameters.size).map { |tuple| values(tuple, parameters, str_choices, int_choices) }
        end.uniq
      end
      private_class_method :grouped_tuples

      # Include literals from the guard (and their neighbors) when they lie outside
      # the default [-1, 0, 1] set, so guards like `x.between?(10, 20)` have witnesses.
      def self.integers(guard)
        raw = integer_literals(guard).reject { |num| VALUES.include?(num) }.uniq
        neighbors = raw.flat_map { |num| [num - 1, num + 1] }
        (VALUES + raw + neighbors).uniq.take(MAX_INTEGERS)
      end

      # The empty string, the literals and at least one string that is none of
      # them, so that a guard excluding every literal also has a witness.
      def self.strings(sources)
        found = ([""] + string_literals(sources)).uniq.take(MAX_STRINGS)
        fresh = ("a".."z").reject { |text| found.include?(text) }.take([3 - found.size, 1].max)
        (found + fresh).map { |text| Generator::Values.codepoints(text) }
      end

      def self.options(type, strings, integers = VALUES)
        case type
        when IR::BOOLEAN then %w[false true]
        when IR::STRING then strings
        when IR::INTEGER_ARRAY then ARRAYS.values
        else integers
        end
      end
      private_class_method :options

      def self.integer_literals(expr)
        return [expr.value] if expr.is_a?(IR::Literal) && expr.type == IR::INTEGER
        if expr.is_a?(IR::Unary) && expr.operator == :-@ && expr.argument.is_a?(IR::Literal) &&
           expr.argument.type == IR::INTEGER
          return [-expr.argument.value]
        end
        return expr.flat_map { |item| integer_literals(item) } if expr.is_a?(Array)
        return [] unless expr.is_a?(IR::Expression)

        expr.to_h.values.flat_map { |child| integer_literals(child) }
      end
      private_class_method :integer_literals

      def self.string_literals(expr)
        return [expr.value] if expr.is_a?(IR::Literal) && expr.type == IR::STRING
        return expr.flat_map { |item| string_literals(item) } if expr.is_a?(Array)
        return [] unless expr.is_a?(IR::Expression)

        expr.to_h.values.flat_map { |child| string_literals(child) }
      end
      private_class_method :string_literals

      def self.values(tuple, parameters, strings, integers = VALUES)
        tuple.zip(parameters).map do |number, param|
          case param.type
          when IR::BOOLEAN then number.zero? ? "false" : "true"
          when IR::STRING then strings[number]
          when IR::INTEGER_ARRAY then ARRAYS.fetch(number)
          else integers[number]
          end
        end
      end

      def self.mixed_assignments(count)
        [1, 3, 9, 27].flat_map do |stride|
          VALUES.permutation.map do |order|
            Array.new(count) { |index| order[(index / stride) % VALUES.size] }
          end
        end
      end
      private_class_method :mixed_assignments
    end

    # Translate typed terms into the standalone proof module.
    module Terms
      private

      def emit(expr)
        case expr
        when IR::Literal then literal(expr.value)
        when IR::Lift then lift(expr) { emit(expr.argument) }
        when IR::Variable then name(expr.name)
        when IR::Binary then binary(expr)
        when IR::Unary then unary(expr)
        else composite(expr)
        end
      end

      def binary(expr)
        return "(Int.fdiv #{emit(expr.left)} #{emit(expr.right)})" if expr.operator == :/
        return "(Int.fmod #{emit(expr.left)} #{emit(expr.right)})" if expr.operator == :%
        return "(#{expr.operator} #{emit(expr.left)} #{emit(expr.right)})" if IR::MIN_MAX.include?(expr.operator)

        concat = expr.operator == :+ && [IR::STRING, IR::INTEGER_ARRAY].include?(expr.type)
        op = concat ? "++" : Strategy::OPS.fetch(expr.operator)
        term = "(#{emit(expr.left)} #{op} #{emit(expr.right)})"
        IR::COMPARISONS.include?(expr.operator) ? "(decide #{term})" : term
      end

      def composite(expr)
        case expr
        when IR::ArrayLiteral, IR::Send, IR::Iteration then emit_list(expr)
        when IR::Call then "(subject #{expr.arguments.map { |arg| emit(arg) }.join(' ')})"
        when IR::Let then "(let #{name(expr.name)} := #{emit(expr.value)}; #{emit(expr.body)})"
        when IR::Conditional then branch(expr)
        else raise ArgumentError, "unsupported expression"
        end
      end

      INTEGER_PREDICATE_TERMS = {
        zero?: ->(arg) { "(decide (#{arg} = 0))" },
        positive?: ->(arg) { "(decide (#{arg} > 0))" },
        negative?: ->(arg) { "(decide (#{arg} < 0))" },
        even?: ->(arg) { "(decide (Int.fmod #{arg} 2 = 0))" },
        odd?: ->(arg) { "(decide (Int.fmod #{arg} 2 ≠ 0))" }
      }.freeze

      def unary(expr)
        arg = emit(expr.argument)
        return "((Int.natAbs #{arg}) : Int)" if expr.operator == :abs
        return INTEGER_PREDICATE_TERMS.fetch(expr.operator).call(arg) if IR::INTEGER_PREDICATES.include?(expr.operator)
        return list_unary(expr.operator, arg) if IR::ARRAY_UNARY.include?(expr.operator)

        "(#{expr.operator == :! ? '!' : '-'} #{arg})"
      end

      def branch(expr)
        "(if #{emit(expr.condition)} then #{emit(expr.consequent)} else #{emit(expr.alternative)})"
      end
    end

    # Encode names because IR symbols may contain arbitrary Ruby punctuation.
    class Strategy
      include Generator::Values
      include Terms
      include ListSupport
      include DivisionSupport
      include FetchBounds
      include CounterexampleProof
      extend ProofSpans

      OPS = IR::ARITHMETIC.to_h { |op| [op, op.to_s] }.merge(
        :== => "=", :!= => "≠", :< => "<", :<= => "≤", :> => ">", :>= => "≥", :"&&" => "&&", :"||" => "||"
      ).freeze

      # A String literal is a list with one element per character. Lean's default
      # depth of 512 fails on literals of a few hundred characters.
      RECURSION = "set_option maxRecDepth 10000"

      def initialize(theorem)
        @theorem = theorem
      end

      def source
        target = @theorem.target
        return unless supported?(target)

        definition = subject_definition(target)
        proofs = @theorem.obligations.each_with_index.map { |item, i| proof(item, i) }.join("\n")
        <<~LEAN
          #{RECURSION}
          open scoped Classical
          #{QUIET if lists?}
          #{helper_definitions}
          #{definition}
          #{fetch_checks if safety_checks?}
          #{proofs}
        LEAN
      end

      private

      def subject_definition(target)
        "noncomputable def subject #{parameters(target)} : #{TYPES.fetch(target.body.type)} := " \
          "#{emit(target.body)}"
      end

      def supported?(target)
        params = target.parameters + @theorem.parameters
        TYPES.key?(target.body.type) &&
          params.all? { |param| IR::INPUTS.value?(param.type) || param.type == IR::INTEGER_ARRAY }
      end

      def name(key)
        "v#{key.encoding.name.unpack1('H*')}_#{key.to_s.unpack1('H*')}"
      end

      def parameters(node)
        node.parameters.map { |p| "(#{name(p.name)} : #{TYPES.fetch(p.type)})" }.join(" ")
      end

      def bindings(limit = nil)
        items = limit ? @theorem.bindings.take(limit) : @theorem.bindings
        items.map { |b| "let #{name(b.name)} := #{emit(b.value)}; " }.join
      end

      def proof(item, index)
        goal = emit(item.claim)
        goal = "(#{emit(item.guard)} → #{goal})" if item.guard
        statement = "#{bindings}#{goal}"
        witness = existence(item.guard, index) if item.guard
        <<~LEAN
          #{witness}
          theorem claim#{index} #{parameters(@theorem)} : #{statement} := by
            #{tactics(statement, item)}
          #print axioms claim#{index}
        LEAN
      end

      def tactics(statement, item = nil)
        return list_tactics(item) if lists?

        facts = item ? div_facts_for(item.guard, item.claim) : []
        prefix = facts.empty? ? "" : "#{facts.join('; ')}; "
        steps = tactic_steps(statement, has_facts: !facts.empty?)
        "#{prefix}#{steps.join(' <;> ')}"
      end

      def tactic_steps(statement, has_facts:)
        steps = []
        steps << "(try dsimp only at *)" if has_facts
        unfold = tactic_unfold_names(statement)
        steps << "(try simp only [#{unfold}]#{' at *' if has_facts})" unless unfold.empty?
        # A guard often decides most branches. Simplify first: the time `split`
        # needs doubles with every branch that is left.
        steps << "(try simp_all)"
        if statement.include?("if ") || emit(@theorem.target.body).include?("if ") || clamp?
          steps << "(repeat' split)"
        end
        steps << "(try simp_all)"
        steps << "(try intros)" if has_facts
        # `first` reports only its last failure. Repeat `decide` so that Lean's
        # refutation of a false closed comparison is not hidden by `grind`.
        steps << "(first | omega | decide | grind | decide)"
        steps
      end

      def tactic_unfold_names(statement)
        names = []
        names << "subject" if statement.include?("subject")
        names << "rubyClamp" if clamp?
        names << "rubyBetween" if between?
        names.join(", ")
      end

      # A concrete witness suffices. Failure to find one leaves the goal open.
      def existence(guard, index)
        params = parameters(@theorem)
        prefix = "∃ #{params}, " unless params.empty?
        <<~LEAN
          theorem reachable#{index} : #{prefix}#{bindings}#{emit(guard)} := by
            #{params.empty? ? 'decide' : witness_tactics(guard)}
          #print axioms reachable#{index}
        LEAN
      end

      def witness_tactics(guard)
        # A guard can depend on literals through a local or a call of the target.
        sources = [guard, *@theorem.bindings.map(&:value), @theorem.target.body]
        candidates = GuardWitnesses.tuples(@theorem.parameters, sources).map do |values|
          "| refine ⟨#{values.join(', ')}, ?_⟩; decide"
        end
        (["first"] + candidates).join("\n  ")
      end
    end
  end
end
