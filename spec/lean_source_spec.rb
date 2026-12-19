# frozen_string_literal: true

require_relative "support/lean_toolchain"

RSpec.describe "Lean sources" do
  include LeanToolchain::Helpers

  let(:root) { File.expand_path("..", __dir__) }
  # The axioms of Lean's standard classical logic. Anything else (sorryAx,
  # Lean.ofReduceBool from native evaluation, or a user axiom) is a proof hole.
  let(:allowed_axioms) { %w[propext Classical.choice Quot.sound] }

  it "rejects proof holes and unchecked declarations in Lean sources" do
    files = Dir.glob("lean/**/*.lean", base: root, flags: File::FNM_DOTMATCH)
    expect(files).not_to be_empty
    files.each { |file| expect(File.read(File.join(root, file))).not_to match(LeanToolchain::SOURCE_HOLES), file }
  end

  it "keeps the Lake configuration free of options that weaken checking" do
    expect(File).not_to exist(File.join(root, "lakefile.lean")), "keep the Lake configuration in lakefile.toml"
    expect(File.read(File.join(root, "lakefile.toml"))).not_to match(LeanToolchain::CONFIG_HOLES)
  end

  it "proves every declaration under lean/RSpecLean/Ruby from the standard axioms only" do
    require_lean!

    modules = LeanToolchain.modules(root, "RSpecLean/Ruby")
    expect(modules).not_to be_empty
    run_lake("build", *modules) # a file the RSpecLean library does not build fails here as an unknown target
    axioms = LeanToolchain.parse_axioms(run_lake("env", "lean", "--stdin", input: LeanToolchain.axioms_script(modules)))
    expect(axioms.keys).to include("RSpecLean.Ruby.distance_comm")
    unexpected = axioms.transform_values { |used| used - allowed_axioms }.reject { |_, extra| extra.empty? }
    expect(unexpected).to be_empty, "declarations use axioms outside #{allowed_axioms.join(', ')}: #{unexpected}"
  end
end
