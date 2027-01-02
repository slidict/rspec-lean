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
      INTERRUPTED = :interrupted
      @mutex = Mutex.new
      @entries = {}

      # A waiter has its own startup budget. Timing out here must leave the
      # original process alone, since other proofs may still be waiting for it.
      class Startup
        def initialize
          @ready = ConditionVariable.new
          @done = false
        end

        def wait(mutex, timeout)
          deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
          until @done
            remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
            unless remaining.positive?
              return Result.new(:timeout, nil, "", "Waiting for Lean exceeded startup_timeout (#{timeout}s)")
            end

            @ready.wait(mutex, remaining)
          end
          @failure
        end

        def finish(failure)
          @failure = failure
          @done = true
          @ready.broadcast
        end
      end

      module_function

      def key(lean)
        path = Toolchain.locate(lean) || lean
        real = File.realpath(path)
        stat = File.stat(real)
        [real, stat.mtime.to_i, stat.mtime.nsec, stat.size].freeze
      rescue SystemCallError
        lean
      end

      def reset!
        @mutex.synchronize { @entries.clear }
      end

      def ensure(dir, lean, timeout, &)
        share_startup([Process.pid, key(lean)], timeout) do
          File.write("#{dir}/Warmup.lean", SOURCE)
          run(dir, timeout, &)
        end
      end

      # An exception or a killed thread says nothing about Lean itself, so the
      # runs waiting for an interrupted startup start Lean again.
      def share_startup(entry_key, timeout)
        failure = INTERRUPTED
        startup = nil
        @mutex.synchronize do
          while (running = @entries[entry_key])
            shared = running.wait(@mutex, timeout)
            return shared unless shared.equal?(INTERRUPTED)
          end
          @entries[entry_key] = startup = Startup.new
        end
        failure = yield
      ensure
        finish(entry_key, startup, failure) if startup
      end

      def finish(entry_key, startup, failure)
        @mutex.synchronize do
          @entries.delete(entry_key) if failure && @entries[entry_key].equal?(startup)
          startup.finish(failure)
        end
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
        return if !expired && status.success?

        out, out_cut = OutcomeClassifier.read_stream("#{dir}/warmup_stdout")
        err, err_cut = OutcomeClassifier.read_stream("#{dir}/warmup_stderr")
        note = failure_note(expired, timeout, out_cut || err_cut)
        Result.new(expired ? :timeout : :crashed, status, out, "rspec-lean: #{note}\n#{err}", nil)
      end

      def failure_note(expired, timeout, cut)
        return "Lean startup exceeded startup_timeout (#{timeout}s)" if expired
        return "Lean output exceeded #{OutcomeClassifier::OUTPUT_LIMIT} bytes during startup" if cut

        "Lean startup failed"
      end
    end
  end
end
