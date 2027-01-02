# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "../counterexample/search"
require_relative "child"
require_relative "strategy"
require_relative "toolchain"
require_relative "warmup"

module RSpecLean
  module Prover
    Result = Data.define(:outcome, :status, :stdout, :stderr, :counterexample, :detail, :checked) do
      def initialize(outcome:, status:, stdout:, stderr:, counterexample: nil, detail: nil, checked: nil)
        super
      end

      def proved? = outcome == :proved
    end

    # Classifies Lean process exit status, output limits, and axiom reports.
    module OutcomeClassifier
      FORBIDDEN = /\b(?:sorry|admit|axiom|native_decide|implemented_by|unsafe)\b/
      ALLOWED = %w[propext Classical.choice Quot.sound].freeze
      REPORT = /^'(\w+)' (?:does not depend on any axioms|depends on axioms: \[([^\]]*)\])\r?$/
      LOCATED_ERROR = /^Proof\.lean:(\d+):(\d+): error\b/
      # Lean gave up on a proof, which says nothing about whether the goal is true.
      # The elaborator, the runtime and the kernel word their limits differently.
      LIMIT = Regexp.union(
        "maximum recursion depth has been reached", "(deterministic) timeout", "deep recursion was detected",
        "(kernel) deep recursion detected", "(kernel) deterministic timeout",
        "(kernel) excessive memory consumption detected"
      )
      # Bytes kept from each output stream. More than this means Lean misbehaved.
      OUTPUT_LIMIT = 1024**2

      module_function

      def read_stream(path)
        text = File.open(path, "rb") { |file| file.read(OUTPUT_LIMIT + 1) }.to_s
        [text.byteslice(0, OUTPUT_LIMIT).force_encoding(Encoding::UTF_8).scrub, text.bytesize > OUTPUT_LIMIT]
      end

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

    # Only generated modules cross the process boundary.
    class Runner
      include OutcomeClassifier

      DEFAULT_TIMEOUT = 10
      DEFAULT_STARTUP_TIMEOUT = 60

      # `timeout` limits each Lean proof run. `startup_timeout` separately limits
      # the first-time Lean startup warm-up. `download_timeout` separately limits
      # a first-time download of Lean (nil: no overall limit).
      def initialize(timeout: DEFAULT_TIMEOUT, startup_timeout: DEFAULT_STARTUP_TIMEOUT, lean: "lean",
                     auto_download: nil, cache_dir: nil, download_timeout: nil,
                     search: Counterexample::Search.new)
        @timeout = validate_positive!("timeout", timeout)
        @startup_timeout = validate_positive!("startup_timeout", startup_timeout)
        lean = File.path(lean)
        @lean = lean.match?(%r{[/\\]}) ? File.expand_path(lean) : lean
        @auto_download = auto_download
        @cache_dir = cache_dir
        @download_timeout = DownloadDeadline.validate!(download_timeout)
        @search = search
      end

      def run(theorem)
        strategy = Strategy.new(theorem)
        source = strategy.source
        return Result.new(:unsupported, nil, "", "", nil) unless source
        return Result.new(:forbidden, nil, "", "", nil) if source.match?(FORBIDDEN)

        search_outcome = @search.call(theorem)
        return confirm_counterexample(strategy, search_outcome) if search_outcome.candidate

        within_workspace { |dir| run_in(dir, source) }.with(checked: search_outcome.checked)
      end

      private

      def validate_positive!(name, seconds)
        return seconds if seconds.is_a?(Numeric) && seconds.positive?

        raise ArgumentError, "#{name} must be a positive number of seconds, got #{seconds.inspect}"
      end

      def confirm_counterexample(strategy, search_outcome)
        candidate = search_outcome.candidate
        ce_source = strategy.counterexample_source(candidate)
        return Result.new(:forbidden, nil, "", "", nil) if ce_source.match?(FORBIDDEN)

        result = within_workspace { |dir| run_in(dir, ce_source) }
        classify_counterexample(result, candidate, search_outcome.checked)
      end

      def classify_counterexample(result, candidate, checked)
        case result.outcome
        when :proved then result.with(outcome: :counterexample, counterexample: candidate.inputs,
                                      detail: candidate, checked:)
        when :not_proved
          # Leave checked unset: the search did find a candidate, but Lean could not check it.
          return result if "#{result.stdout}\n#{result.stderr}".match?(LIMIT)

          result.with(outcome: :disagreement, counterexample: nil, detail: candidate, checked:)
        else result.with(detail: candidate, checked:)
        end
      end

      def run_in(dir, source)
        kind, lean = Toolchain.resolve(@lean, auto_download: @auto_download, cache_dir: @cache_dir,
                                              download_timeout: @download_timeout)
        return Result.new(:lean_unavailable, nil, "", lean, nil) if kind == :missing

        File.write("#{dir}/lean-toolchain", "#{Toolchain::NAME}\n")
        failure = Warmup.ensure(dir, lean, @startup_timeout) { |*args| spawn_lean(lean, dir, *args) }
        return failure if failure

        File.write("#{dir}/Proof.lean", source)
        execute(dir, lean, source)
      end

      # A failed cleanup never replaces the result or an exception already raised.
      # On Windows a file still held open by Lean cannot be removed.
      def within_workspace
        dir = Dir.mktmpdir
        yield dir
      ensure
        cleanup_workspace(dir) if dir
      end

      def cleanup_workspace(dir)
        FileUtils.remove_entry(dir)
      rescue SystemCallError => e
        warn "rspec-lean: could not remove a temporary directory: #{e.message}"
      end

      def execute(dir, lean, source)
        pid = spawn_lean(lean, dir, "Proof.lean", @timeout, "#{dir}/stdout", "#{dir}/stderr")
      rescue Errno::ENOENT, Errno::EACCES => e
        Result.new(:lean_unavailable, nil, "", e.message, nil)
      rescue SystemCallError => e
        Result.new(:crashed, nil, "", e.message, nil)
      else
        collect(pid, dir, source)
      end

      def spawn_lean(lean, dir, file, limit, out_path, err_path)
        Process.spawn({ "ELAN_TOOLCHAIN" => Toolchain::NAME }, [lean, "lean"], "-j1", file,
                      **options(dir, limit, out_path, err_path))
      end

      def collect(pid, dir, source)
        status, expired = Child.new(pid, @timeout).wait
        out, out_cut = OutcomeClassifier.read_stream("#{dir}/stdout")
        err, err_cut = OutcomeClassifier.read_stream("#{dir}/stderr")
        return Result.new(:timeout, status, out, err, nil) if expired

        outcome = OutcomeClassifier.classify(status, "#{out}\n#{err}", source)
        return Result.new(outcome, status, out, err, nil) if outcome == :proved || !(out_cut || err_cut)

        Result.new(:crashed, status, out, "#{err}\nrspec-lean: Lean output exceeded #{OUTPUT_LIMIT} bytes", nil)
      end

      def options(dir, limit = @timeout, out_path = "#{dir}/stdout", err_path = "#{dir}/stderr")
        opts = { chdir: dir, out: out_path, err: err_path }
        opts[windows? ? :new_pgroup : :pgroup] = true
        opts[:rlimit_cpu] = capped(Process::RLIMIT_CPU, limit.ceil + 1) if defined?(Process::RLIMIT_CPU)
        opts[:rlimit_as] = capped(Process::RLIMIT_AS, 8 * (1024**3)) if defined?(Process::RLIMIT_AS)
        # One byte over the kept size, so a cut stream is still detectable.
        opts[:rlimit_fsize] = capped(Process::RLIMIT_FSIZE, OUTPUT_LIMIT + 1) if defined?(Process::RLIMIT_FSIZE)
        opts
      end

      def windows? = File::ALT_SEPARATOR == "\\"

      def capped(resource, requested) = [requested, Process.getrlimit(resource).last].min
    end
  end
end
