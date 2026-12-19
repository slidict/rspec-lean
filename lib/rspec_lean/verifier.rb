# frozen_string_literal: true

require_relative "analyzer/validator"
require_relative "generator/theorem_generator"
require_relative "prover/runner"

module RSpecLean
  # Runs one specification through the pipeline and maps the outcome to a Result.
  #
  # Stages, in order: method resolution and source reading, Prism parsing,
  # transformation to IR and type checking (Analyzer::Validator), Lean
  # statement generation (Generator::TheoremGenerator), then proving (the
  # injected prover, by default Prover::Runner). Everything before the prover is
  # pure apart from reading source files, so it runs without Lean. Processes and
  # temporary files stay in the prover.
  class Verifier
    # The analysed declaration: its IR theorem and the generated Lean statements.
    Analysis = Data.define(:theorem, :statements)

    # Prover outcomes that mean the environment, not the proof, failed.
    ENVIRONMENT = {
      lean_unavailable: "Lean is not available",
      timeout: "Lean exceeded the time limit",
      crashed: "Lean failed to run"
    }.freeze
    LOCATED = /\A(?<file>.+?):(?<line>\d+)(?::(?<column>\d+))?: (?<reason>.+)\z/m
    # Lean's own report that a closed proposition evaluates to false.
    REFUTED = /Tactic `decide` proved that the proposition.*is false/m

    def initialize(prover:, validator: Analyzer::Validator.new, generator: Generator::TheoremGenerator.new)
      @prover = prover
      @validator = validator
      @generator = generator
    end

    def call(spec)
      analysis = analyze(spec)
    rescue SpecificationError => e
      self.class.unsupported(e.message, spec)
    else
      self.class.interpret(@prover.run(analysis.theorem), spec)
    end

    def analyze(spec)
      theorem = @validator.validate(spec)
      Analysis.new(theorem, @generator.generate(theorem))
    end

    class << self
      # Unsupported syntax or declarations, with the location the analysis reported.
      def unsupported(message, spec)
        match = LOCATED.match(message)
        return Result.unsupported(message, location: spec.location) unless match

        location = [match[:file], Integer(match[:line]), match[:column]&.then { |column| Integer(column) }].compact
        Result.unsupported(match[:reason], location: location)
      end

      def interpret(outcome, spec)
        output = "#{outcome.stdout}\n#{outcome.stderr}"
        case outcome.outcome
        when :proved then Result.proved
        when :not_proved then Result.unproved(message: lean_errors(output))
        when :counterexample then refuted(outcome, output)
        when :unsupported then Result.unsupported("Lean cannot express these types", location: spec.location)
        when :forbidden then Result.error("Lean proof audit failed for #{label(spec)}", reason: :forbidden)
        else environment(outcome, output, spec)
        end
      end

      private

      # The runner reports a counterexample for a false closed comparison. Report one
      # only when Lean itself refuted the proposition.
      def refuted(outcome, output)
        return Result.unproved(message: lean_errors(output)) unless output.match?(REFUTED)

        Result.counterexample(outcome.counterexample, message: lean_errors(output))
      end

      def environment(outcome, output, spec)
        reason = outcome.outcome
        summary = ENVIRONMENT.fetch(reason) { raise ArgumentError, "unknown prover outcome: #{reason.inspect}" }
        detail = output.strip.lines.first(5).join.strip
        message = "#{summary} while verifying #{label(spec)}"
        Result.error(detail.empty? ? message : "#{message}: #{detail}", reason: reason)
      end

      def lean_errors(output)
        lines = output.lines.map(&:rstrip).reject(&:empty?)
        start = lines.index { |line| line.match?(/: error\b/) }
        (start ? lines.drop(start) : lines).first(8).join("\n")
      end

      def label(spec)
        "#{spec.target}##{spec.method_name}"
      end
    end
  end
end
