# frozen_string_literal: true

require_relative "support/integration_process"
require_relative "support/lean_toolchain"

# End-to-end checks in separate processes, one per load mode: rspec_lean only,
# RSpec only, Minitest only. Proofs run next to ordinary examples. Examples
# that prove with real Lean are tagged :lean so the CI lean job runs them.
# What each example in the fixtures must report.
SHARED_STATUSES = {
  "IntegrationCalculator#distance" => "proved",
  "OffByOneCalculator#increment" => "counterexample",
  "TrappedDistance#distance" => "counterexample",
  "EarlyReturnDistance#distance" => "counterexample",
  "ClassMethodCalculator.shift" => "proved",
  "ClassMethodCalculator.difference" => "proved",
  "ModuleFunctionCalculator.clamp_nonneg" => "proved",
  "WrongKeywordCalculator.difference" => "counterexample",
  "IntegrationList#doubled" => "proved",
  "TripledList#doubled" => "counterexample",
  "EmptyTrapList#total" => "counterexample",
  "DestructiveList#doubled" => "unsupported"
}.freeze
RSPEC_STATUSES = {
  "IntegrationCalculator proves #distance" => "passed",
  "IntegrationCalculator runs ordinary examples" => "passed",
  "IntegrationCalculator does not load Minitest" => "passed",
  "OffByOneCalculator proves #increment" => "failed",
  "TrappedDistance proves #distance" => "failed",
  "EarlyReturnDistance proves #distance" => "failed",
  "Label proves #format" => "passed",
  "Label proves #visible" => "passed",
  "Label proves #flag" => "failed",
  "ClassMethodCalculator proves .shift" => "passed",
  "ClassMethodCalculator proves .difference" => "passed",
  "ModuleFunctionCalculator proves .clamp_nonneg" => "passed",
  "WrongKeywordCalculator proves .difference" => "failed",
  "IntegrationList proves #doubled" => "passed",
  "TripledList proves #doubled" => "failed",
  "EmptyTrapList proves #total" => "failed",
  "DestructiveList proves #doubled" => "failed"
}.freeze
MINITEST_RESULTS = {
  "test_distance" => ".", "test_ordinary" => ".", "test_rspec_not_loaded" => ".",
  "test_off_by_one" => "F", "test_trapped_distance" => "F", "test_early_return" => "F",
  "test_class_method_shift" => ".", "test_eigenclass_difference" => ".",
  "test_module_function_clamp_nonneg" => ".", "test_wrong_keyword_expectation" => "F",
  "test_list_doubled" => ".", "test_list_tripled" => "F", "test_list_empty_trap" => "F",
  "test_list_destructive" => "F",
  "test_format" => ".", "test_visible" => ".", "test_flag" => "."
}.freeze

RSpec.shared_context "with integration processes" do
  include LeanToolchain::Helpers

  let(:root) { IntegrationProcess::ROOT }
  let(:missing_lean) { { "INTEGRATION_LEAN" => File.join(root, "nonexistent/lean") } }
end

RSpec.describe "Integration with rspec_lean only" do
  include_context "with integration processes"

  it "proves distance, refuses the wrong methods and loads no framework", :lean do
    require_lean!

    output = IntegrationProcess.shared
    expect(output["loaded"]).to be_empty
    expect(output["results"].transform_values(&:first)).to eq(SHARED_STATUSES)
  end

  it "reports a missing Lean, a crash and a timeout as errors" do
    Dir.mktmpdir do |dir|
      crash = IntegrationProcess.fake_lean(dir, "crash", "echo 'lean: internal panic' >&2; exit 3")
      slow = IntegrationProcess.fake_lean(dir, "slow", "exec sleep 30")
      runs = { missing_lean => "lean_unavailable", { "INTEGRATION_LEAN" => crash } => "crashed",
               { "INTEGRATION_LEAN" => slow, "INTEGRATION_TIMEOUT" => "1" } => "timeout" }
      runs.each do |env, reason|
        result = IntegrationProcess.shared(env:)["results"].fetch("IntegrationCalculator#distance")
        expect(result).to eq(["error", reason])
      end
    end
  end
end

RSpec.describe "Integration with RSpec only" do
  include_context "with integration processes"

  it "passes only the proved example and keeps ordinary examples running", :lean do
    require_lean!

    results = IntegrationProcess.rspec
    expect(results.transform_values(&:first)).to eq(RSPEC_STATUSES)
    expect(results["Label proves #flag"][2]).to include("Verification failed with counterexample", "enabled=true")
    expect(results["OffByOneCalculator proves #increment"][2])
      .to include("Verification failed with counterexample for OffByOneCalculator#increment", "a=0")
    expect(results["WrongKeywordCalculator proves .difference"][2])
      .to include("Verification failed with counterexample for WrongKeywordCalculator.difference")
    expect(results["TripledList proves #doubled"][2])
      .to include("Verification failed with counterexample for TripledList#doubled")
    expect(results["EmptyTrapList proves #total"][2])
      .to include("Verification failed with counterexample for EmptyTrapList#total", "xs=[]")
    expect(results["DestructiveList proves #doubled"][2]).to include("Verification unsupported", "map!")
    expect(results["EarlyReturnDistance proves #distance"][2])
      .to include("Verification failed with counterexample", "a=1000000, b=0")
  end
end

RSpec.describe "Integration with RSpec only without Lean" do
  include_context "with integration processes"

  it "fails proofs with a VerificationError when Lean is missing" do
    results = IntegrationProcess.rspec(env: missing_lean)
    ["IntegrationCalculator proves #distance", "ClassMethodCalculator proves .shift",
     "ClassMethodCalculator proves .difference", "ModuleFunctionCalculator proves .clamp_nonneg",
     "WrongKeywordCalculator proves .difference"].each do |description|
      expect(results[description]).to match(["failed", "RSpecLean::VerificationError", /Lean is not available/])
    end
    expect(results["IntegrationCalculator runs ordinary examples"].first).to eq("passed")
    expect(results["EarlyReturnDistance proves #distance"][1]).to eq("RSpecLean::VerificationError")
  end
end

RSpec.describe "Integration with Minitest only" do
  include_context "with integration processes"

  it "passes only the proved test and keeps ordinary tests running", :lean do
    require_lean!

    results, output = IntegrationProcess.minitest
    expect(results).to eq(MINITEST_RESULTS)
    expect(output).to include("Verification failed with counterexample for OffByOneCalculator#increment",
                              "Verification failed with counterexample for WrongKeywordCalculator.difference",
                              "Verification failed with counterexample for EarlyReturnDistance#distance",
                              "Verification failed with counterexample for TripledList#doubled",
                              "Verification failed with counterexample for EmptyTrapList#total",
                              "Verification unsupported for DestructiveList#doubled")
  end

  it "reports a missing Lean as an error, not a failure or a pass" do
    results, output = IntegrationProcess.minitest(env: missing_lean)
    expect(results.values_at("test_distance", "test_off_by_one", "test_trapped_distance", "test_early_return",
                             "test_class_method_shift", "test_eigenclass_difference",
                             "test_module_function_clamp_nonneg", "test_wrong_keyword_expectation")).to all(eq("E"))
    expect(results.values_at("test_list_doubled", "test_list_tripled")).to eq(%w[E E])
    expect(results.values_at("test_list_destructive", "test_ordinary")).to eq(%w[F .])
    expect(output).to include("RSpecLean::VerificationError: Lean is not available")
  end
end
