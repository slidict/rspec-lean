# frozen_string_literal: true

module RSpecLean
  module Analyzer
    # IR constructors check operators, branches and lexical scope. Check the
    # resulting signature against the external declaration at the boundary.
    class TypeChecker
      def check(theorem, spec)
        target = theorem.target
        loc = target.location || theorem.location || IR::Location.new(*spec.location, 0)
        check_signature(theorem, spec, loc)
        unless [IR::INTEGER, IR::BOOLEAN].include?(target.body.type)
          raise SpecificationError, "#{loc.file}:#{loc.line}: unsupported return type"
        end

        theorem
      end

      private

      def signature(target)
        target.parameters.map { |param| [param.name, param.type] }
      end

      def check_signature(theorem, spec, loc)
        target = theorem.target
        expected = spec.parameters.transform_values { |klass| IR.type_for(klass) }.to_a
        actual = signature(target)
        return if target.name == spec.method_name && actual == expected && theorem.parameters == target.parameters

        raise SpecificationError, "#{loc.file}:#{loc.line}: inconsistent signature"
      end
    end
  end
end
