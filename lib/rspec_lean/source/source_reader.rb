# frozen_string_literal: true

module RSpecLean
  module Source
    # File access is confined to this replaceable boundary.
    module SourceReader
      Document = Data.define(:path, :text)

      def self.read(path)
        Document.new(path, File.binread(path))
      rescue SystemCallError, ArgumentError => e
        raise SpecificationError, "Cannot read #{path}: #{e.message}"
      end
    end
  end
end
