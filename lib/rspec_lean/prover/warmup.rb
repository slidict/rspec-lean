# frozen_string_literal: true

require_relative "child"
require_relative "toolchain"

module RSpecLean
  module Prover
    # Tracks which resolved Lean binaries have completed their initial startup
    # warm-up in this Ruby process. The first Lean invocation on a cold cache
    # (for example, on Windows after downloading Lean) runs a trivial file
    # under startup_timeout so cold startup time is not charged against the
    # per-proof timeout.
    module Warmup
      SOURCE = "theorem rspecLeanWarmup : True := trivial\n"
      @mutex = Mutex.new
      @warmed = {}

      module_function

      def key(lean)
        path = Toolchain.locate(lean) || lean
        real = File.realpath(path)
        stat = File.stat(real)
        [real, stat.mtime.to_i, stat.mtime.nsec, stat.size].freeze
      rescue SystemCallError
        lean
      end

      def warmed?(entry_key)
        @mutex.synchronize { @warmed.key?(entry_key) }
      end

      def mark_warmed(entry_key)
        @mutex.synchronize { @warmed[entry_key] = true }
      end

      def reset!
        @mutex.synchronize { @warmed.clear }
      end

      def ensure(dir, lean, timeout, &spawner)
        entry_key = key(lean)
        return nil if warmed?(entry_key)

        File.write("#{dir}/Warmup.lean", SOURCE)
        status_or_failure = run(dir, timeout, &spawner)
        return status_or_failure if status_or_failure.is_a?(Result)

        mark_warmed(entry_key) if status_or_failure == :ok
        nil
      end

      def run(dir, timeout)
        pid = yield("Warmup.lean", timeout, "#{dir}/warmup_stdout", "#{dir}/warmup_stderr")
      rescue Errno::ENOENT, Errno::EACCES => e
        Result.new(:lean_unavailable, nil, "", e.message, nil)
      rescue SystemCallError => e
        Result.new(:crashed, nil, "", e.message, nil)
      else
        collect(pid, dir, timeout)
      end

      def collect(pid, dir, timeout)
        status, expired = Child.new(pid, timeout).wait
        return timeout_result(status, dir, timeout) if expired

        status.exitstatus&.zero? ? :ok : :retry
      end

      def timeout_result(status, dir, timeout)
        out, = OutcomeClassifier.read_stream("#{dir}/warmup_stdout")
        err, = OutcomeClassifier.read_stream("#{dir}/warmup_stderr")
        note = "rspec-lean: Lean startup exceeded startup_timeout (#{timeout}s)"
        detail = err.strip.empty? ? note : "#{err}\n#{note}"
        Result.new(:timeout, status, out, detail, nil)
      end
    end
  end
end
