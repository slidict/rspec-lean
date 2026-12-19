# frozen_string_literal: true

require "tmpdir"
require_relative "strategy"

module RSpecLean
  module Prover
    Result = Data.define(:outcome, :status, :stdout, :stderr, :counterexample) do
      def proved? = outcome == :proved
    end

    # Only generated modules cross the process boundary.
    class Runner
      FORBIDDEN = /\b(?:sorry|admit|axiom|native_decide|implemented_by|unsafe)\b/
      ALLOWED = %w[propext Classical.choice Quot.sound].freeze
      REPORT = /^'(\w+)' (?:does not depend on any axioms|depends on axioms: \[([^\]]*)\])$/

      def initialize(timeout: 10, lean: "lean")
        raise ArgumentError unless timeout.positive?

        @timeout = timeout
        @lean = lean
      end

      def run(theorem)
        source = Strategy.new(theorem).source
        return Result.new(:forbidden, nil, "", "", nil) if source.match?(FORBIDDEN)

        Dir.mktmpdir do |dir|
          File.write("#{dir}/Proof.lean", source)
          result = execute(dir, source.scan(/^#print axioms (\w+)$/).flatten)
          check_instance(result, theorem)
        end
      end

      private

      # Closed comparisons have exactly one input, the empty assignment.
      def check_instance(result, theorem)
        return result unless result.outcome == :not_proved && theorem.parameters.empty?
        return result unless theorem.obligations.any? { |item| false_comparison?(item) }

        result.with(outcome: :counterexample, counterexample: {}.freeze)
      end

      def false_comparison?(item)
        case item
        in IR::Obligation[guard: nil, claim: IR::Binary[operator:, left: IR::Literal[value: x],
                                                       right: IR::Literal[value: y]]]
          IR::COMPARISONS.include?(operator) && !x.public_send(operator, y)
        else
          false
        end
      end

      def execute(dir, expected)
        pid = Process.spawn([@lean, "lean"], "-j1", "Proof.lean", **options(dir))
        status, expired = wait(pid)
        out = File.read("#{dir}/stdout").scrub
        err = File.read("#{dir}/stderr").scrub
        Result.new(expired ? :timeout : classify(status, "#{out}\n#{err}", expected), status, out, err, nil)
      rescue Errno::ENOENT => e
        Result.new(:lean_unavailable, nil, "", e.message, nil)
      end

      def options(dir)
        opts = { chdir: dir, pgroup: true, out: "#{dir}/stdout", err: "#{dir}/stderr" }
        opts[:rlimit_cpu] = @timeout.ceil + 1 if defined?(Process::RLIMIT_CPU)
        opts[:rlimit_as] = 8 * (1024**3) if defined?(Process::RLIMIT_AS)
        opts
      end

      def wait(pid)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + @timeout
        loop do
          finished = Process.wait2(pid, Process::WNOHANG)
          return [finished.last, false] if finished

          remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
          break unless remaining.positive?

          sleep [remaining, 0.01].min
        end
        Process.kill("KILL", -pid)
        [Process.wait2(pid).last, true]
      end

      def classify(status, output, expected)
        return :crashed unless [0, 1].include?(status.exitstatus)
        return :forbidden if output.match?(FORBIDDEN)

        return :not_proved unless status.success?

        audit(output.scan(REPORT), expected)
      end

      def audit(reports, expected)
        return :forbidden if reports.any? { |_, list| (list.to_s.split(/,\s*/) - ALLOWED).any? }
        return :forbidden unless expected.any? && reports.map(&:first).sort == expected.sort

        :proved
      end
    end
  end
end
