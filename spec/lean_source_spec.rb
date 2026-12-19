# frozen_string_literal: true

RSpec.describe "Lean sources" do
  let(:root) { File.expand_path("..", __dir__) }

  it "rejects proof holes and unchecked declarations" do
    forbidden = /\b(?:sorry|axiom|admit|extern|implemented_by|unsafe|opaque|native_decide)\b/
    files = Dir.glob("lean/**/*.lean", base: root, flags: File::FNM_DOTMATCH)
    expect(files).not_to be_empty
    files.each do |file|
      expect(File.read(File.join(root, file))).not_to match(forbidden), file
    end
  end
end
