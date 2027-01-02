# frozen_string_literal: true

module RSpecLean
  # Formats non-passing verification results for test adapter failures and errors.
  module FailureFormatter
    module_function

    def format(spec, result)
      name = label(spec)
      return error_message(name, result) if result.error?

      prefix, detail = failure_parts(name, result)
      present?(detail) ? "#{prefix}: #{detail}" : prefix
    end

    def label(spec)
      spec.respond_to?(:label) ? spec.label : "#{spec.target}##{spec.method_name}"
    end

    def failure_parts(label, result)
      case result.status
      when :unproved then ["Verification unproved for #{label}", result.message]
      when :counterexample
        ["Verification failed with counterexample for #{label}", counterexample_detail(result)]
      when :unsupported
        ["Verification unsupported for #{label}", join_details(result.reason, result.message, at(result.location))]
      else
        raise ArgumentError, "cannot format status: #{result.status.inspect}"
      end
    end

    def counterexample_detail(result)
      join_details(format_counterexample(result.counterexample), result.message, at(result.location))
    end

    def at(location)
      "at #{location.join(':')}" if location
    end

    def join_details(*parts)
      present_parts = parts.select { |part| present?(part) }
      return nil if present_parts.empty?

      present_parts.join("; ")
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
