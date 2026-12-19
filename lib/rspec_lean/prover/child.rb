# frozen_string_literal: true

module RSpecLean
  module Prover
    # A spawned Lean process with a deadline. However waiting ends, including by
    # an exception such as Interrupt, the child and its descendants are stopped
    # and reaped: the child runs in its own process group, so a terminal's
    # SIGINT never reaches it.
    class Child
      def initialize(pid, timeout)
        @pid = pid
        @timeout = timeout
      end

      # Returns the status and whether the deadline killed the child.
      def wait
        status = poll
        return [status, false] if status

        # Check again right before killing: a child that just finished keeps its real status.
        status = Process.wait2(@pid, Process::WNOHANG)&.last
        return [status, false] if status

        killed = kill
        status = Process.wait2(@pid).last
        [status, killed && killed_by_deadline?(status)]
      ensure
        reap unless status
      end

      private

      def windows? = File::ALT_SEPARATOR == "\\"

      def poll
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + @timeout
        loop do
          finished = Process.wait2(@pid, Process::WNOHANG)
          return finished.last if finished

          remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
          return unless remaining.positive?

          sleep [remaining, 0.01].min
        end
      end

      # On POSIX a SIGKILL shows in the status, so a child that exited on its own
      # just before the kill keeps its result. Windows reports only an exit code.
      def killed_by_deadline?(status)
        windows? || (status.signaled? && status.termsig == Signal.list.fetch("KILL"))
      end

      # Kills the whole tree: the process group on POSIX, and with taskkill on
      # Windows, where killing elan's launcher alone would leave the real Lean
      # running. Returns false when the child had already gone.
      def kill
        windows? ? kill_tree : Process.kill("KILL", -@pid)
        true
      rescue Errno::ESRCH
        false
      end

      def kill_tree
        killer = Process.spawn("taskkill", "/T", "/F", "/PID", @pid.to_s, out: File::NULL, err: File::NULL)
        Process.kill("KILL", @pid) unless Process.wait2(killer).last.success?
      rescue Errno::ENOENT, Errno::EACCES
        Process.kill("KILL", @pid)
      end

      def reap
        kill
        Process.wait(@pid)
      rescue Errno::ECHILD
        nil
      end
    end
  end
end
