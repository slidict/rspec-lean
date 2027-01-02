# frozen_string_literal: true

require_relative "analyzer/validator"
require_relative "failure_formatter"
require_relative "generator/theorem_generator"
require_relative "prover/runner"

module RSpecLean
  # Runs one specification through the pipeline and maps the outcome to a Result.
  #
  # Stages, in order: method resolution and source reading, Prism parsing,
  # transformation to IR and type checking (Analyzer::Validator), a check that
  # the IR can be expressed as Lean statements (Generator::TheoremGenerator),
  # then proving (the injected prover, by default Prover::Runner). The
  # generated statements are not passed on: the prover receives the IR theorem
  # and translates it itself through Prover::Strategy. The generation step only
  # rejects a declaration it cannot express, with a SpecificationError.
  # Everything before the prover is pure apart from reading source files, so it
  # runs without Lean. Processes and temporary files stay in the prover.
  class Verifier
    # Prover outcomes that mean the environment, not the proof, failed.
    ENVIRONMENT = {
      lean_unavailable: "Lean is not available",
      timeout: "Lean exceeded the time limit",
      crashed: "Lean failed to run"
    }.freeze
    # Linear time: the file part cannot contain a colon, except for a Windows
    # drive letter, so a message cannot be split in more than one way. The
    # timeout is only an extra guard.
    LOCATED = Regexp.new(
      '\A(?<file>(?:[A-Za-z]:)?[^:\n]*):(?<line>\d+)(?::(?<column>\d+))?: (?<reason>.+)\z',
      Regexp::MULTILINE, timeout: 1.0
    )
    # Lean's own report that a closed proposition evaluates to false.
    REFUTED = /Tactic `decide` proved that the proposition.*is false/m

    def initialize(prover:, validator: Analyzer::Validator.new, generator: Generator::TheoremGenerator.new)
      @prover = prover
      @validator = validator
      @generator = generator
    end

    def call(spec)
      theorem = analyze(spec)
    rescue SpecificationError => e
      self.class.unsupported(e.message, spec)
    else
      self.class.interpret(@prover.run(theorem), spec)
    end

    # Validates the declaration and checks that Lean statements can be generated
    # for it. Returns the IR theorem; the generated text is discarded.
    def analyze(spec)
      theorem = @validator.validate(spec)
      @generator.generate(theorem)
      theorem
    end

    class << self
      # Unsupported syntax or declarations, with the location the analysis reported.
      def unsupported(message, spec)
        match = locate(message)
        return Result.unsupported(message, location: spec.location) unless match

        location = [match[:file], Integer(match[:line]), match[:column]&.then { |column| Integer(column) }].compact
        Result.unsupported(match[:reason], location: location)
      end

      def interpret(outcome, spec)
        output = "#{outcome.stdout}\n#{outcome.stderr}"
        case outcome.outcome
        when :proved then Result.proved
        when :not_proved then unproved(outcome, output)
        when :counterexample then refuted(outcome, output)
        when :disagreement then disagreement(outcome, output, spec)
        when :unsupported then Result.unsupported("Lean cannot express these types", location: spec.location)
        when :forbidden then Result.error("Lean proof audit failed for #{label(spec)}", reason: :forbidden)
        else environment(outcome, output, spec)
        end
      end

      private

      def locate(message)
        LOCATED.match(message)
      rescue Regexp::TimeoutError
        nil
      end

      def unproved(outcome, output)
        errors = lean_errors(output)
        checked = outcome.respond_to?(:checked) ? outcome.checked : nil
        return Result.unproved(message: errors) if checked.nil?

        noun = checked == 1 ? "combination" : "combinations"
        summary = "no counterexample found in #{checked} checked #{noun} (not proved)"
        Result.unproved(message: errors.empty? ? summary : "#{summary}; #{errors}")
      end

      # Report a counterexample only when Lean itself confirmed the refutation.
      def refuted(outcome, output)
        return unproved(outcome, output) unless confirmed_counterexample?(outcome, output)

        detail = outcome.respond_to?(:detail) ? outcome.detail : nil
        return Result.counterexample(outcome.counterexample, message: lean_errors(output)) unless detail

        message = counterexample_message(detail)
        Result.counterexample(outcome.counterexample, message:, location: detail.location)
      end

      def counterexample_message(detail)
        return "ZeroDivisionError (division by zero)" if detail.respond_to?(:error) && detail.error == :zero_division
        if detail.respond_to?(:error) && detail.error == :clamp_bounds
          return "ArgumentError (invalid clamp bounds: min > max)"
        end

        "left=#{detail.left.inspect}, right=#{detail.right.inspect} (#{detail.operator})"
      end

      def confirmed_counterexample?(outcome, output)
        detail = outcome.respond_to?(:detail) ? outcome.detail : nil
        # Older provers refuted only closed propositions, with no candidate.
        return outcome.counterexample == {} && output.match?(REFUTED) unless detail

        exception = detail.respond_to?(:exception?) && detail.exception?
        expected = [exception ? "counterexample_error" : "counterexample_claim"]
        guard = detail.respond_to?(:guard) ? detail.guard : detail.obligation&.guard
        expected << "counterexample_guard" if guard
        classifier = Prover::OutcomeClassifier
        classifier.audit(output.scan(classifier::REPORT), expected) == :proved
      end

      def disagreement(outcome, output, spec)
        detail = outcome.respond_to?(:detail) ? outcome.detail : nil
        inputs = FailureFormatter.format_counterexample(detail&.inputs)
        subject = inputs && !inputs.empty? ? " (#{inputs})" : ""
        target = spec ? " while verifying #{label(spec)}" : ""
        errors = lean_errors(output)
        base = "IR evaluation and Lean disagreed on candidate counterexample#{subject}#{target}"
        Result.error(errors.empty? ? base : "#{base}: #{errors}", reason: :counterexample_mismatch)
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

      def label(spec) = spec.label
    end
  end
end
