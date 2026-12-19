# frozen_string_literal: true

module RSpecLean
  # Base error class for all RSpecLean errors.
  class Error < StandardError; end

  # Raised when a proof specification DSL block is invalid.
  class SpecificationError < Error; end

  # Raised when verification cannot complete due to an execution or configuration error.
  class VerificationError < Error; end
end
