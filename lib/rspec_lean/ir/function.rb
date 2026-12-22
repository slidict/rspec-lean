# frozen_string_literal: true

require_relative "expressions"

module RSpecLean
  module IR
    # Parameter order determines the call signature.
    module Signature
      include Node

      private

      def parameter_scope
        check_list(parameters, Parameter)
        check(ordered_parameter_kinds?, "positional parameters must precede keyword parameters")
        scope = parameters.to_h { |param| [param.name, param.type] }
        check(scope.size == parameters.size, "duplicate parameter")
        scope
      end

      def ordered_parameter_kinds?
        seen_keyword = false
        parameters.each do |param|
          return false if seen_keyword && param.positional?

          seen_keyword = true if param.keyword?
        end
        true
      end
    end

    FUNCTION_KINDS = %i[instance singleton].freeze

    Function = Data.define(:name, :parameters, :body, :location, :kind) do
      include Signature

      def initialize(kind: :instance, **fields)
        super(**fields, kind:)
      end

      def validate
        check_name(name)
        check(FUNCTION_KINDS.include?(kind), "invalid function kind")
        check(body.is_a?(Expression), "expected a function body")
        body.check_scope(parameter_scope, nil)
      end

      def singleton?
        kind == :singleton
      end

      def instance?
        kind == :instance
      end
    end
  end
end
