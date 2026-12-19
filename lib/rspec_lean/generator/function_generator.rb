# frozen_string_literal: true

require_relative "expression_generator"

module RSpecLean
  module Generator
    # Emit one standalone definition with its semantics dependency.
    class FunctionGenerator
      def self.binders(parameters)
        binder_list(parameters).join(" ")
      end

      def self.binder_list(parameters)
        parameters.each_with_index.map do |param, i|
          "(v#{i} : #{ExpressionGenerator.type_name(param.type)})"
        end
      end

      def generate(target)
        raise SpecificationError, "expected IR function" unless target.instance_of?(IR::Function)

        name = ExpressionGenerator.identifier(target)
        signature = [name, self.class.binders(target.parameters)].join(" ").rstrip
        type = ExpressionGenerator.type_name(target.body.type)
        body = ExpressionGenerator.new(target.parameters).generate(target.body)
        "import RSpecLean.Ruby.Semantics\n\ndef #{signature} : #{type} :=\n  #{body}\n"
      end
    end
  end
end
