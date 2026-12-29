# frozen_string_literal: true

require "open3"
require "optparse"

module SpinLint
  module Strict
    # spin-strict [option...] ENTRY... [-- compiler option...]
    class CLI
      BANNER = "spin-strict [option...] ENTRY... [-- compiler option...]\n\n" \
               "Refuses dynamic execution in the files that say `# strict: true`. ENTRY is a program, such as a test, that loads them.\n\n"

      ACCEPTED = {
        "Declared dynamic" => "declared", "Type guards" => "guard", "Unavoidable" => "unavoidable", "Allowed with a reason" => "allowed"
      }.freeze

      def initialize(args)
        cut = args.index("--") || args.size
        @compiler = args.drop(cut + 1)
        @mode = :check
        @signatures = []
        @folders = []
        @entries = options.parse(args.take(cut))
        @failed = nil
      rescue OptionParser::ParseError => e
        @failed = e.message
      end

      def run
        raise Error, @failed if @failed
        return help if @mode == :help
        raise Error, "name a program that loads the files, such as test/sample_test.rb" if @entries.empty?

        send(@mode)
      rescue Error, RBS::ParsingError => e
        warn "spin-strict: #{e.message}"
        2
      end

      private

      def options
        OptionParser.new(BANNER) do |flags|
          flags.on("--rbs DIR", "Signatures (default: sig)") { |dir| @signatures << dir }
          flags.on("--in DIR", "Where the files are (default: lib)") { |dir| @folders << dir }
          flags.on("--base REF", "Refuse a file that is strict in REF and no longer here, and a todo file that grew") { |ref| @base = ref }
          flags.on("--todo", "Accept what the files that are not strict have now, in #{Todo::FILE}") { @mode = :todo }
          flags.on("--report", "Count, and refuse nothing") { @mode = :report }
          flags.on("--suggest", "List the files that could be strict today") { @mode = :suggest }
          flags.on("-h", "--help") { @mode = :help }
        end
      end

      def help
        puts options
        0
      end

      def check
        errors = strict_errors + todo_errors + base_errors
        printer = Printer.new(checker.sources)
        errors.each { |finding| printer.show(finding) }
        summary(errors.size, checker.strict)
        errors.empty? ? 0 : 1
      end

      def summary(errors, strict)
        accepted = findings_in(strict).reject(&:error?).map(&:status).tally
        unreached = checker.unreached(strict).size
        puts "spin-strict: #{errors} errors in #{strict.size} strict files#{" (accepted: #{counted(accepted)})" if accepted.any?}"
        puts "spin-strict: #{unreached} methods were not checked, for no entry calls them. --report lists them." if unreached.positive?
      end

      def todo
        found = loose_errors
        Todo.of(found).write
        puts "spin-strict: #{found.size} places written to #{Todo::FILE}"
        0
      end

      def suggest
        ready = checker.sources.keys - checker.strict - checker.unchecked - checker.findings.select(&:error?).map(&:file)
        puts ready
        0
      end

      def report
        strict = checker.strict
        rows(strict, findings_in(strict)).each { |label, value| puts format("%-28s %8s", label, value) }
        unreached = checker.unreached(strict)
        puts "", "Not checked, for no entry calls them:", unreached if unreached.any?
        0
      end

      def rows(strict, found)
        {
          "Strict files" => "#{strict.size} / #{checker.sources.size}",
          "Files no entry loads" => checker.unchecked.size,
          "Errors in strict files" => found.count(&:error?),
          **ACCEPTED.transform_values { |status| found.map(&:status).count(status) },
          "Errors in the other files" => loose_errors.size
        }
      end

      def counted(tally) = tally.sort.map { |status, count| "#{count} #{status}" }.join(", ")

      def checker
        @checker ||= begin
          dirs = @signatures.empty? ? ["sig"].select { |dir| File.directory?(dir) } : @signatures
          Checker.new(files, Signatures.new(dirs), Compiler.new(dirs, [*defaults, *@compiler]).run(@entries))
        end
      end

      def defaults = File.directory?("lib") ? %w[--strict-require -I lib] : %w[--strict-require]

      def files
        folders = @folders.empty? ? ["lib"] : @folders
        found = folders.flat_map { |dir| Dir[File.join(dir, "**/*.rb")] }.map { |file| file.delete_prefix("./") }.uniq.sort
        found.empty? ? raise(Error, "no Ruby files in #{folders.join(", ")}") : found
      end

      def findings_in(files) = checker.findings.select { |finding| files.include?(finding.file) }
      def strict_errors = findings_in(checker.strict).select(&:error?) | checker.findings.select(&:comment?)
      def loose_errors = findings_in(checker.sources.keys - checker.strict).select(&:error?).reject(&:comment?)

      def todo_errors
        list = Todo.read or return []
        spent = list.spent(loose_errors)
        puts "spin-strict: #{spent} places in #{Todo::FILE} are fixed. Run spin-strict --todo to take them out." if spent.positive?
        list.fresh(loose_errors)
      end

      def base_errors
        ref = @base || Base.of_pull_request
        return [] unless ref

        base = Base.new(ref)
        [*base.lost.select(&:error?), Todo.growth(Todo.read(base.read(Todo::FILE)), Todo.read)].compact
      end
    end
  end
end
