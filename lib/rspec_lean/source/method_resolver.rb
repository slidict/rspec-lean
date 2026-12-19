# frozen_string_literal: true

module RSpecLean
  module Source
    # A source location alone can point at a define_method block.
    class MethodResolver
      def initialize(reader: SourceReader)
        @reader = reader
      end

      def resolve(target, name)
        method = target.public_instance_method(name)
        raise SpecificationError, "#{name} belongs to #{method.owner}, not #{target}" unless method.owner == target

        path, line = method.source_location
        raise SpecificationError, "No Ruby source for #{name}" if !path || path.start_with?("(", "<") || path == "-e"

        document = @reader.read(path)
        Parser::RubyParser.new(document.text, document.path).parse(line, name)
        [path, line]
      rescue NameError
        raise SpecificationError, "Unknown public instance method #{target}##{name}"
      end
    end
  end
end
