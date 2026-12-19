# frozen_string_literal: true

require_relative "expressions"

module RSpecLean
  module IR
    # Parameter order determines the positional call signature.
    module Signature
      include Node

      private

      def parameter_scope
        check_list(parameters, Parameter)
        scope = parameters.to_h { |param| [param.name, param.type] }
        check(scope.size == parameters.size, "duplicate parameter")
        scope
      end
    end

    Function = Data.define(:name, :parameters, :body, :location) do
      include Signature

      def validate
        check_name(name)
        check(body.is_a?(Expression), "expected a function body")
        body.check_scope(parameter_scope, self)
      end
    end
  end
end
