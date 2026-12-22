# frozen_string_literal: true

module RSpecLean
  module Source
    # A source location alone can point at a define_method block.
    class MethodResolver
      def initialize(reader: SourceReader)
        @reader = reader
      end

      def resolve(target, name, kind: :instance)
        owner = expected_owner(target, kind)
        method = find_method(target, owner, name, kind)
        verify_ownership(method, target, owner, name)

        path, line = source_position(method)
        document = @reader.read(path)
        definition = Parser::RubyParser.new(document.text, document.path).parse(line, name, kind:)
        verify_origin(method, definition.location)
        [path, line]
      end

      private

      def expected_owner(target, kind)
        case kind
        when :instance
          raise SpecificationError, "target must be a Class" unless target.is_a?(Class)

          target
        when :singleton
          raise SpecificationError, "target must be a Class or Module" unless target.is_a?(Module)

          Object.instance_method(:singleton_class).bind_call(target)
        else
          raise SpecificationError, "unknown method kind #{kind.inspect}"
        end
      end

      def find_method(target, owner, name, kind)
        Module.instance_method(:public_instance_method).bind_call(owner, name)
      rescue NameError => e
        raise unless e.instance_of?(NameError)

        label = kind == :singleton ? "singleton method #{target}.#{name}" : "instance method #{target}##{name}"
        raise SpecificationError, "Unknown public #{label}"
      end

      def verify_ownership(method, target, owner, name)
        raise SpecificationError, "#{name} belongs to #{method.owner}, not #{target}" unless method.owner.equal?(owner)
        return if method.original_name == name

        raise SpecificationError, "#{name} is aliased from #{method.original_name}"
      end

      def source_position(method)
        path, line = method.source_location
        if !path || path.start_with?("(", "<") || path == "-e"
          raise SpecificationError, "No Ruby source for #{method.name}"
        end

        [path, line]
      end

      # A string eval can supply a filename but has no file-backed instruction sequence.
      # Older Rubies expose columns only in the VM's code_location metadata.
      def verify_origin(method, location)
        code = RubyVM::InstructionSequence.of(method) if defined?(RubyVM::InstructionSequence)
        range = [location.start_line, location.start_column, location.end_line, location.end_column]
        return if code&.absolute_path && code.to_a[9] == :method && code.to_a[4][:code_location] == range

        raise SpecificationError, "Cannot verify source of #{method.name}"
      end
    end
  end
end
