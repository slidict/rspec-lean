# frozen_string_literal: true

require_relative "support/lean_toolchain"

RSpec.describe "Lean sources", :lean do
  let(:root) { File.expand_path("..", __dir__) }
  it "rejects proof holes and unchecked declarations in Lean sources" do
    files = Dir.glob("lean/**/*.lean", base: root, flags: File::FNM_DOTMATCH)
    expect(files).not_to be_empty
    files.each do |file|
      source = File.read(File.join(root, file))
      expect(source).not_to match(LeanToolchain::SOURCE_HOLES), file
      expect(source).not_to match(LeanToolchain::META_COMMANDS), file
    end
  end

  it "keeps the Lake configuration free of options that weaken checking" do
    expect(File).not_to exist(File.join(root, "lakefile.lean")), "keep the Lake configuration in lakefile.toml"
    expect(File.read(File.join(root, "lakefile.toml"))).not_to match(LeanToolchain::CONFIG_HOLES)
  end
end

RSpec.describe "Lean source filters", :lean do
  %w[stop admit admitGoal admitAllGoals sorry sorryAx].each do |hole|
    it "rejects #{hole} in proofs" do
      expect("example : False := by #{hole}").to match(LeanToolchain::SOURCE_HOLES)
    end
  end

  ["import Lean", "import Lean.Elab", "elab", "elab_rules", "run_cmd", "run_elab", "run_tac", "macro",
   "macro_rules", "syntax", "initialize", "builtin_initialize", "meta", "#eval"].each do |command|
    it "rejects #{command} in proof sources" do
      expect(command).to match(LeanToolchain::META_COMMANDS)
    end
  end
end

RSpec.describe "Lean axioms", :lean do
  include LeanToolchain::Helpers

  let(:root) { File.expand_path("..", __dir__) }
  # The axioms of Lean's standard classical logic. Anything else (sorryAx,
  # Lean.ofReduceBool from native evaluation, or a user axiom) is a proof hole.
  let(:allowed_axioms) { %w[propext Classical.choice Quot.sound] }

  it "proves every declaration in the Ruby library and tests from the standard axioms only" do
    require_lean!

    modules = LeanToolchain.modules(root, "RSpecLean/Ruby")
    expect(modules).not_to be_empty
    modules << "RubyTests"
    run_lake("build", "--wfail", *modules)
    axioms = LeanToolchain.parse_axioms(run_lake("env", "lean", "--stdin", input: LeanToolchain.axioms_script(modules)))
    expect(axioms.keys).to include("RSpecLean.Ruby.distance_comm", "RSpecLean.Ruby.distance_eq_abs",
                                   "RubyTests.calculator_distance")
    unexpected = axioms.transform_values { |used| used - allowed_axioms }.reject { |_, extra| extra.empty? }
    expect(unexpected).to be_empty, "declarations use axioms outside #{allowed_axioms.join(', ')}: #{unexpected}"
  end
end
