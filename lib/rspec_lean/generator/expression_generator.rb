# frozen_string_literal: true

require_relative "../ir/theorem"

module RSpecLean
  module Generator
    # Shared value encoding for standalone definitions and checked proofs.
    module Values
      TYPES = { integer: "Int", boolean: "Bool", string: "(List Nat)", nil: "(Option Unit)",
                optional_integer: "(Option Int)", optional_boolean: "(Option Bool)",
                optional_string: "(Option (List Nat))", integer_array: "List Int" }.freeze

      def self.codepoints(text)
        "[#{text.codepoints.join(', ')}]"
      end

      def literal(value)
        case value
        when Integer then "(#{value} : Int)"
        when String then "(#{Values.codepoints(value)} : List Nat)"
        when NilClass then "(none : Option Unit)"
        when TrueClass then "true"
        when FalseClass then "false"
        else raise SpecificationError, "unsupported literal"
        end
      end

      def lift(node)
        value = node.argument.type == IR::NIL_TYPE ? "none" : "some #{yield}"
        "(#{value} : #{TYPES.fetch(node.type)})"
      end
    end

    # Local names are positional. A nested let extends only its body's scope.
    class ExpressionGenerator
      include Values

      OPERATORS = %i[+ - * / % min max -@ abs ! zero? positive? negative? even? odd?
                     < <= > >= == != && || length sum empty? reverse].zip(
                       %w[add sub mul div mod intMin intMax neg abs logicalNot
                          isZero isPositive isNegative isEven isOdd
                          lt le gt ge equal unequal logicalAnd logicalOr
                          arrayLength arraySum arrayEmpty arrayReverse]
                     ).to_h.freeze
      # Integer operators that mean something else on Arrays.
      ARRAY_OPERATORS = { :+ => "arrayConcat", :== => "arrayEqual", :!= => "arrayUnequal" }.freeze
      SENDS = { include?: "arrayInclude", fetch: "arrayFetch", clamp: "clamp", between?: "between" }.freeze
      ITERATIONS = { map: "arrayMap", select: "arraySelect", reject: "arrayReject", count: "arrayCount",
                     any?: "arrayAny", all?: "arrayAll" }.freeze

      def self.identifier(target)
        raw = target.name.to_s.b
        suffix = raw.match?(/\A[a-zA-Z][a-zA-Z0-9]*\z/) ? raw : "x_#{raw.unpack1('H*')}"
        "fn_#{suffix}"
      end

      def self.type_name(type)
        TYPES.fetch(type) { raise SpecificationError, "unsupported Lean type" }
      end

      def initialize(parameters = [], target = nil)
        @target = target
        @scope = parameters.to_h { |param| [param.name, param.type] }
        @names = parameters.each_with_index.to_h { |param, i| [param.name, "v#{i}"] }
      end

      def generate(expression)
        raise SpecificationError, "expected IR expression" unless expression.is_a?(IR::Expression)

        expression.check_scope(@scope, @target)
        @next_local = 0
        render(expression, @names)
      end

      def bind(binding)
        value = generate(binding.value)
        name = "v#{@names.size}"
        @scope[binding.name] = binding.value.type
        @names[binding.name] = name
        "let #{name} := #{value}; "
      end

      private

      def render(node, names)
        case node
        when IR::Literal, IR::Lift then render_value(node, names)
        when IR::Variable then names.fetch(node.name)
        when IR::Call then application(node, names)
        when IR::Let then local(node, names)
        when IR::Conditional then conditional(node, names)
        when IR::Unary, IR::Binary then operation(node, names)
        else render_array(node, names)
        end
      end

      def render_array(node, names)
        case node
        when IR::ArrayLiteral then "([#{node.elements.map { |element| render(element, names) }.join(', ')}] : List Int)"
        when IR::Send then send_call(node, names)
        when IR::Iteration then iteration(node, names)
        else raise SpecificationError, "unsupported IR expression"
        end
      end

      def render_value(node, names)
        return literal(node.value) if node.is_a?(IR::Literal)

        lift(node) { render(node.argument, names) }
      end

      def send_call(node, names)
        args = [node.receiver, *node.arguments].map { |part| render(part, names) }
        "(RSpecLean.Ruby.#{SENDS.fetch(node.name)} #{args.join(' ')})"
      end

      def iteration(node, names)
        name = "l#{@next_local}"
        @next_local += 1
        body = render(node.body, names.merge(node.parameter => name))
        "(RSpecLean.Ruby.#{ITERATIONS.fetch(node.name)} #{render(node.receiver, names)} (fun #{name} => #{body}))"
      end

      def operation(node, names)
        op = operator_name(node)
        if node.is_a?(IR::Unary)
          "(RSpecLean.Ruby.#{op} #{render(node.argument, names)})"
        else
          op = "concat" if node.type == IR::STRING
          right = render(node.right, names)
          right = "(fun _ => #{right})" if IR::LOGICAL.include?(node.operator)
          "(RSpecLean.Ruby.#{op} #{render(node.left, names)} #{right})"
        end
      end

      def operator_name(node)
        array = node.is_a?(IR::Binary) && node.left.type == IR::INTEGER_ARRAY
        (array && ARRAY_OPERATORS[node.operator]) ||
          OPERATORS.fetch(node.operator) { raise SpecificationError, "unsupported operator" }
      end

      def application(node, names)
        args = node.arguments.map { |arg| render(arg, names) }
        "(#{[self.class.identifier(@target), *args].join(' ')})"
      end

      def local(node, names)
        name = "l#{@next_local}"
        @next_local += 1
        body = render(node.body, names.merge(node.name => name))
        "(RSpecLean.Ruby.binding #{render(node.value, names)} (fun #{name} => #{body}))"
      end

      def conditional(node, names)
        yes = render(node.consequent, names)
        no = render(node.alternative, names)
        "(RSpecLean.Ruby.choose #{render(node.condition, names)} (fun _ => #{yes}) (fun _ => #{no}))"
      end
    end
  end
end
