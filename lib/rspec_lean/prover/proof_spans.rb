# frozen_string_literal: true

module RSpecLean
  module Prover
    # Locates the generated proofs in a Lean source. Strategy extends it, so the
    # methods are Strategy's own class methods.
    module ProofSpans
      # Where each generated proof sits in the source: its `by` as [line, column]
      # in Lean's numbering (1-based lines, 0-based columns) and the last line
      # before its axiom report. Only errors inside these spans are failed proofs.
      def proof_spans(source)
        lines = source.lines
        lines.each_with_index.filter_map do |line, index|
          column = line.index(/:= by\s*$/) or next
          report = ((index + 1)...lines.size).find { |i| lines[i].start_with?("#print axioms ") } || lines.size
          [[index + 1, column + 3], report]
        end
      end

      # Whether every [line, column] position lies inside a generated proof.
      def within_proofs?(source, positions)
        spans = proof_spans(source)
        positions.all? do |line, column|
          spans.any? { |(first, start), last| ([line, column] <=> [first, start]) >= 0 && line <= last }
        end
      end
    end
  end
end
