# frozen_string_literal: true

module RSpecLean
  # Formats non-passing verification results for test adapter failures and errors.
  module FailureFormatter
    module_function

    def format(spec, result)
      label = "#{spec.target}##{spec.method_name}"
      return error_message(label, result) if result.error?

      prefix, detail = failure_parts(label, result)
      present?(detail) ? "#{prefix}: #{detail}" : prefix
    end

    def failure_parts(label, result)
      case result.status
      when :unproved
        ["Verification unproved for #{label}", result.message]
      when :counterexample
        ["Verification failed with counterexample for #{label}", format_counterexample(result.counterexample)]
      when :unsupported
        ["Verification unsupported for #{label}", result.reason]
      else
        raise ArgumentError, "cannot format status: #{result.status.inspect}"
      end
    end

    def error_message(label, result)
      present?(result.message) ? result.message : "Verification error for #{label}"
    end

    def format_counterexample(counterexample)
      case counterexample
      when nil then nil
      when Hash then counterexample.map { |name, value| "#{name}=#{value.inspect}" }.join(", ")
      when Array then counterexample.map(&:inspect).join(", ")
      when String then counterexample
      else counterexample.inspect
      end
    end

    def present?(value)
      !value.nil? && !value.to_s.empty?
    end
  end
end
