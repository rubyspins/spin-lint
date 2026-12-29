# frozen_string_literal: true

module SpinLint
  module Strict
    # Writes a finding: rule, place, code, what happened, where it came from, and what to do.
    class Printer
      FOREIGN = "It is already dynamic in the library. Convert it at"
      BOXED = "The compiler can't tell what this is called on. Convert or declare the receiver, or allow it with `# strict: allow REASON`."

      def initialize(sources) = @sources = sources

      def show(finding)
        puts "#{finding.file}:#{finding.line}: #{finding.status} [#{finding.rule}]", ""
        code(finding)
        puts "  #{finding.message}", ""
        chain(finding.why)
        puts "  #{finding.advice || advice(finding)}", ""
      end

      private

      # Columns count bytes, and the caret counts characters.
      def code(finding)
        line = @sources[finding.file]&.lines&.at(finding.line - 1)
        return if line.nil? || line.strip.empty?

        puts "  #{line.strip}"
        puts "  #{carets(finding, line)}" if finding.end_col
        puts
      end

      def carets(finding, line)
        before = line.byteslice(0, finding.col).to_s.lstrip.length
        "#{" " * before}#{"^" * line.byteslice(finding.col...finding.end_col).to_s.length}"
      end

      def chain(why)
        return if why.empty?

        own, library = split(why)
        [*own, *library.first(1)].each { |hop| puts "  #{[place(hop), hop["role"], hop["rbs"], hop["note"]].compact.join(" ")}" }
        puts
      end

      # The steps in the project, then those from the first one in a library on. A step without a line is the compiler's own.
      def split(why)
        steps = why.reject { |hop| hop["line"] == 0 }
        cut = steps.index { |hop| place(hop).to_s.start_with?("/") } || steps.size
        [steps.first(cut), steps.drop(cut)]
      end

      def place(hop)
        file = hop["file"].to_s
        "#{File.expand_path(file).delete_prefix("#{Dir.pwd}/")}:#{hop["line"]} " unless file.empty?
      end

      def advice(finding)
        return BOXED if finding.rule == DYNAMIC_CALL

        own, library = split(finding.why)
        return "#{FOREIGN} #{place(own.last).strip}, or declare the slot in sig/." if own.any? && library.any?

        notes = finding.why.map { |hop| hop["note"].to_s }.join(" ")
        _, text = ADVICE.find { |note, _| notes.match?(note) }
        text || "The value was already dynamic where it came from. Convert it there, or declare the slot in sig/."
      end
    end
  end
end
