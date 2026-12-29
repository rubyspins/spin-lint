# frozen_string_literal: true

module SpinLint
  module Strict
    # A Ruby file: whether it is strict, what it allows, and its methods.
    class Source
      # Prism's own list of magic comments leaves out a malformed one, so the comments are read here.
      DIRECTIVE = /\A#\s*(?:-\*-\s*)?strict:\s*(.*?)\s*(?:-\*-)?\s*\z/
      ALLOW = /# strict: allow \S/

      attr_reader :path, :lines

      def initialize(path, text = File.read(path, encoding: "UTF-8"))
        @path = path
        @lines = text.lines(chomp: true)
        @result = Prism.parse(text)
      end

      def tree = @result.value
      def strict? = switches.any? && switches.all? { |_, value| value == "true" }

      # [[line, value]] of each `# strict:` above the code. An allowance is not a switch.
      def switches
        @switches ||= head.filter_map do |comment|
          value = comment.slice[DIRECTIVE, 1]
          [comment.location.start_line, value] if value && !value.match?(/\Aallow\b/)
        end
      end

      def bad_switches = switches.take(1).reject { |_, value| value == "true" || value == "false" } + switches.drop(1)

      # `# strict: false` with an allowance next to it says why the file is not strict.
      def off_with_reason? = switches.any? { |line, value| value == "false" && [line - 1, line + 1].any? { |near| allowance?(near) } }

      # At the end of the line, or on a line of its own above it.
      def allowed?(line) = allowance?(line) || (alone?(line - 1) && allowance?(line - 1))

      def methods = @methods ||= Methods.of(tree)
      def method_at(line) = methods.select { |method| method.lines.cover?(line) }.min_by { |method| method.lines.size }

      # The call written at exactly this place.
      def call(line, col, end_line, end_col, name) = calls[[line, col, end_line, end_col, name]]

      private

      def head
        first = tree.statements.body.first&.location&.start_offset || Float::INFINITY
        @result.comments.select { |comment| comment.location.start_offset < first }
      end

      def alone?(line) = line.positive? && text(line).lstrip.start_with?("#")
      def allowance?(line) = line.positive? && comments_by_line[line].to_s.match?(ALLOW)
      def text(line) = @lines[line - 1].to_s
      def comments_by_line = @comments_by_line ||= @result.comments.to_h { |comment| [comment.location.start_line, comment.slice] }

      def calls
        @calls ||= tree.breadth_first_search_all { |node| node.is_a?(Prism::CallNode) }.to_h do |node|
          place = node.location
          [[place.start_line, place.start_column, place.end_line, place.end_column, node.name.to_s], node]
        end
      end
    end
  end
end
