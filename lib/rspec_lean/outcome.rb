# frozen_string_literal: true

module RSpecLean
  # Evaluates a specification with the configured verifier and maps non-proved outcomes.
  module Outcome
    module_function

    def evaluate(spec, &on_failure)
      result = RSpecLean.verify(spec)
      return result if result.proved?

      message = FailureFormatter.format(spec, result)
      raise VerificationError, message if result.error?

      on_failure.call(message)
      result
    end
  end
end
