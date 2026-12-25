# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "child"
require_relative "strategy"
require_relative "toolchain"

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
      LOCATED_ERROR = /^Proof\.lean:(\d+):(\d+): error\b/
      # Bytes kept from each output stream. More than this means Lean misbehaved.
      OUTPUT_LIMIT = 1024**2

      # `timeout` limits each Lean run. `download_timeout` separately limits a
      # first-time download of Lean (nil: no overall limit).
      def initialize(timeout: 10, lean: "lean", auto_download: nil, cache_dir: nil, download_timeout: nil)
        raise ArgumentError unless timeout.positive?

        @timeout = timeout
        lean = File.path(lean)
        @lean = lean.match?(%r{[/\\]}) ? File.expand_path(lean) : lean
        @auto_download = auto_download
        @cache_dir = cache_dir
        @download_timeout = DownloadDeadline.validate!(download_timeout)
      end

      def run(theorem)
        source = Strategy.new(theorem).source
        return Result.new(:unsupported, nil, "", "", nil) unless source
        return Result.new(:forbidden, nil, "", "", nil) if source.match?(FORBIDDEN)

        within_workspace { |dir| check_instance(run_in(dir, source), theorem) }
      end

      private

      def run_in(dir, source)
        File.write("#{dir}/Proof.lean", source)
        File.write("#{dir}/lean-toolchain", "#{Toolchain::NAME}\n")
        execute(dir, source)
      end

      # A failed cleanup never replaces the result or an exception already raised.
      # On Windows a file still held open by Lean cannot be removed.
      def within_workspace
        dir = Dir.mktmpdir
        yield dir
      ensure
        begin
          FileUtils.remove_entry(dir) if dir
        rescue SystemCallError => e
          warn "rspec-lean: could not remove a temporary directory: #{e.message}"
        end
      end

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

      def execute(dir, source)
        kind, lean = Toolchain.resolve(@lean, auto_download: @auto_download, cache_dir: @cache_dir,
                                              download_timeout: @download_timeout)
        return Result.new(:lean_unavailable, nil, "", lean, nil) if kind == :missing

        pid = Process.spawn({ "ELAN_TOOLCHAIN" => Toolchain::NAME }, [lean, "lean"], "-j1", "Proof.lean",
                            **options(dir))
      rescue Errno::ENOENT, Errno::EACCES => e
        Result.new(:lean_unavailable, nil, "", e.message, nil)
      rescue SystemCallError => e
        Result.new(:crashed, nil, "", e.message, nil)
      else
        collect(pid, dir, source)
      end

      def collect(pid, dir, source)
        status, expired = Child.new(pid, @timeout).wait
        out, out_cut = output("#{dir}/stdout")
        err, err_cut = output("#{dir}/stderr")
        return Result.new(:timeout, status, out, err, nil) if expired

        outcome = classify(status, "#{out}\n#{err}", source)
        return Result.new(outcome, status, out, err, nil) if outcome == :proved || !(out_cut || err_cut)

        Result.new(:crashed, status, out, "#{err}\nrspec-lean: Lean output exceeded #{OUTPUT_LIMIT} bytes", nil)
      end

      # Returns the text kept and whether the stream was cut.
      def output(path)
        text = File.open(path, "rb") { |file| file.read(OUTPUT_LIMIT + 1) }.to_s
        [text.byteslice(0, OUTPUT_LIMIT).force_encoding(Encoding::UTF_8).scrub, text.bytesize > OUTPUT_LIMIT]
      end

      def options(dir)
        opts = { chdir: dir, out: "#{dir}/stdout", err: "#{dir}/stderr" }
        opts[windows? ? :new_pgroup : :pgroup] = true
        opts[:rlimit_cpu] = capped(Process::RLIMIT_CPU, @timeout.ceil + 1) if defined?(Process::RLIMIT_CPU)
        opts[:rlimit_as] = capped(Process::RLIMIT_AS, 8 * (1024**3)) if defined?(Process::RLIMIT_AS)
        # One byte over the kept size, so a cut stream is still detectable.
        opts[:rlimit_fsize] = capped(Process::RLIMIT_FSIZE, OUTPUT_LIMIT + 1) if defined?(Process::RLIMIT_FSIZE)
        opts
      end

      def windows? = File::ALT_SEPARATOR == "\\"

      def capped(resource, requested) = [requested, Process.getrlimit(resource).last].min

      def classify(status, output, source)
        return :crashed unless [0, 1].include?(status.exitstatus)
        return :forbidden if output.match?(FORBIDDEN)

        return failed_proof?(output, source) ? :not_proved : :crashed if status.exitstatus == 1

        audit(output.scan(REPORT), source.scan(/^#print axioms (\w+)$/).flatten)
      end

      # Every error must sit inside a generated proof. Errors elsewhere, such as a
      # failed import at 1:0, mean Lean itself is broken.
      def failed_proof?(output, source)
        errors = output.scan(LOCATED_ERROR).map { |line, column| [Integer(line), Integer(column)] }
        errors.any? && Strategy.within_proofs?(source, errors)
      end

      def audit(reports, expected)
        return :forbidden if reports.any? { |_, list| (list.to_s.split(/,\s*/) - ALLOWED).any? }
        return :forbidden unless expected.any? && reports.map(&:first).sort == expected.sort

        :proved
      end
    end
  end
end
