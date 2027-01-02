# frozen_string_literal: true

require_relative "../ir/theorem"

module RSpecLean
  module Counterexample
    # Extracts integer, string, and constant array literals from IR expressions.
    module LiteralExtractor
      module_function

      # The proof comes first: its literals decide the preconditions, and a method
      # with many literals must not push them past the attempt limit.
      def expressions(theorem)
        [*theorem.bindings.map(&:value),
         *theorem.obligations.flat_map { |item| [item.guard, item.claim] },
         *theorem.conditions, theorem.target.body].compact
      end

      def visit(expr, &block)
        yield expr
        return if negative_literal?(expr)

        expr.each_child { |child| visit(child, &block) }
      end

      def negative_literal?(expr)
        expr.is_a?(IR::Unary) && expr.operator == :-@ && integer_literal?(expr.argument)
      end

      def constant_array(expr)
        items = expr.elements.map { |element| constant_integer(element) }
        items.all?(Integer) ? items.freeze : nil
      end

      def constant_integer(expr)
        return expr.value if integer_literal?(expr)
        return -expr.argument.value if negative_literal?(expr)

        nil
      end

      def integer_literal?(expr)
        expr.is_a?(IR::Literal) && expr.type == IR::INTEGER
      end
    end

    # Enumerates index tuples across parameter candidate lists by increasing
    # sum of indexes so small values are tried first on every parameter.
    module RankEnumerator
      module_function

      def each(params, lists, &block)
        sizes = lists.map(&:size)
        suffix = suffix_maximums(sizes)
        chosen = Array.new(params.size)
        (0..sizes.sum { |size| size - 1 }).each do |rank|
          visit(0, rank, sizes, suffix, chosen) { |indices| yield assignment(params, lists, indices) }
        end
      end

      def suffix_maximums(sizes)
        suffix = Array.new(sizes.size, 0)
        (sizes.size - 2).downto(0) { |idx| suffix[idx] = suffix[idx + 1] + sizes[idx + 1] - 1 }
        suffix
      end

      def visit(index, remaining, sizes, suffix, chosen, &block)
        if index == sizes.size - 1
          chosen[index] = remaining
          return yield chosen
        end

        bounds(remaining, sizes[index] - 1, suffix[index]).each do |value|
          chosen[index] = value
          visit(index + 1, remaining - value, sizes, suffix, chosen, &block)
        end
      end

      def bounds(remaining, max_here, max_rest)
        [0, remaining - max_rest].max..[max_here, remaining].min
      end

      def assignment(params, lists, indices)
        params.each_with_index.to_h { |param, idx| [param.name, lists[idx][indices[idx]]] }.freeze
      end
    end

    # Generates deterministic small candidate values and parameter assignments
    # for pre-proof counterexample search across Integer, Boolean, String, and
    # [Integer] inputs.
    class Candidates
      PRIMARY_INTEGERS = [0, 1, -1, 2, -2].freeze
      EXTRA_INTEGERS = [3, -3, 10, -10].freeze
      BOOLEANS = [false, true].freeze
      BASE_ARRAYS = [[].freeze, [0].freeze, [1].freeze, [-1].freeze,
                     [1, 2].freeze, [1, 1].freeze, [-1, 0, 1].freeze, [2, 1].freeze].freeze
      MAX_SINGLETON_ARRAYS = 4

      def initialize(theorem, &check_time)
        @theorem = theorem
        # Keep every literal: Search already bounds the attempts and the time.
        literals = { integer: {}, string: {}, array: {} }
        LiteralExtractor.expressions(theorem).each do |root|
          LiteralExtractor.visit(root) do |expr|
            check_time&.call
            record_literal(literals, expr)
          end
        end
        @integer_literals, @string_literals, @array_literals = literals.values.map(&:keys)
      end

      def values_for(type)
        case type
        when IR::INTEGER then integers
        when IR::BOOLEAN then BOOLEANS
        when IR::STRING then strings
        when IR::INTEGER_ARRAY then integer_arrays
        else raise ArgumentError, "unsupported candidate type: #{type.inspect}"
        end
      end

      def each_assignment(&block)
        return enum_for(:each_assignment) unless block

        params = @theorem.parameters
        return yield({}.freeze) if params.empty?

        lists = params.map { |param| values_for(param.type) }
        RankEnumerator.each(params, lists, &block)
      end

      private

      # Hash keys keep the order of first appearance without duplicates.
      def record_literal(literals, expr)
        kind, value = if expr.is_a?(IR::ArrayLiteral)
                        [:array, LiteralExtractor.constant_array(expr)]
                      elsif expr.is_a?(IR::Literal) && expr.type == IR::STRING
                        [:string, expr.value]
                      else
                        [:integer, LiteralExtractor.constant_integer(expr)]
                      end
        literals.fetch(kind)[value] = true if value
      end

      def integers
        @integers ||= begin
          neighbors = @integer_literals.flat_map { |num| [num, num - 1, num + 1] }
          (PRIMARY_INTEGERS + neighbors + EXTRA_INTEGERS).uniq.freeze
        end
      end

      def strings
        @strings ||= begin
          found = ([""] + @string_literals).uniq
          fresh = ("a".."z").reject { |text| found.include?(text) }.take(2)
          (found + fresh).map(&:freeze).freeze
        end
      end

      def integer_arrays
        @integer_arrays ||= begin
          extra_singles = (@integer_literals - PRIMARY_INTEGERS).take(MAX_SINGLETON_ARRAYS).map { |num| [num].freeze }
          (BASE_ARRAYS + @array_literals + extra_singles).uniq.freeze
        end
      end
    end
  end
end
