# frozen_string_literal: true

module RSpecLean
  module Source
    # A source location alone can point at a define_method block.
    class MethodResolver
      def initialize(reader: SourceReader)
        @reader = reader
      end

      def resolve(target, name)
        method = find_method(target, name)
        raise SpecificationError, "#{name} belongs to #{method.owner}, not #{target}" unless method.owner == target

        path, line = source_position(method)

        document = @reader.read(path)
        definition = Parser::RubyParser.new(document.text, document.path).parse(line, name)
        verify_origin(method, definition.location)
        [path, line]
      end

      private

      def find_method(target, name)
        target.public_instance_method(name)
      rescue NameError => e
        raise unless e.instance_of?(NameError)

        raise SpecificationError, "Unknown public instance method #{target}##{name}"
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
