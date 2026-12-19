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
        lean = File.path(lean)
        @lean = lean.match?(%r{[/\\]}) ? File.expand_path(lean) : lean
      end

      def run(theorem)
        source = Strategy.new(theorem).source
        return Result.new(:unsupported, nil, "", "", nil) unless source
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
      rescue Errno::ENOENT, Errno::EACCES => e
        Result.new(:lean_unavailable, nil, "", e.message, nil)
      rescue SystemCallError => e
        Result.new(:crashed, nil, "", e.message, nil)
      else
        collect(pid, dir, expected)
      end

      def collect(pid, dir, expected)
        status, expired = wait(pid)
        out = File.read("#{dir}/stdout").scrub
        err = File.read("#{dir}/stderr").scrub
        Result.new(expired ? :timeout : classify(status, "#{out}\n#{err}", expected), status, out, err, nil)
      end

      def options(dir)
        opts = { chdir: dir, out: "#{dir}/stdout", err: "#{dir}/stderr" }
        opts[windows? ? :new_pgroup : :pgroup] = true
        opts[:rlimit_cpu] = capped(Process::RLIMIT_CPU, @timeout.ceil + 1) if defined?(Process::RLIMIT_CPU)
        opts[:rlimit_as] = capped(Process::RLIMIT_AS, 8 * (1024**3)) if defined?(Process::RLIMIT_AS)
        opts
      end

      def windows? = File::ALT_SEPARATOR == "\\"

      def capped(resource, requested)
        [requested, Process.getrlimit(resource).last].min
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
        Process.kill("KILL", windows? ? pid : -pid)
        [Process.wait2(pid).last, true]
      end

      def classify(status, output, expected)
        return :crashed unless [0, 1].include?(status.exitstatus)
        return :forbidden if output.match?(FORBIDDEN)

        return :crashed if status.exitstatus == 1 && !output.match?(/^Proof\.lean:\d+:\d+: error\b/)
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
