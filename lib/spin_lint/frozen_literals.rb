module SpinLint
  # Ruby freezes string literals with --enable-frozen-string-literal, so a gem's files need no comment for it.
  class FrozenLiterals
    COMMENT = "# frozen_string_literal: true"
    # Code to copy into a project of one's own, which decides for itself.
    SAMPLES = %r{\A(?:examples|templates)/}
    PATTERN = /^#{COMMENT}\n\n?/

    # ruby: the files RuboCop checks. specs: the project's gemspecs; an app has none, and decides for itself too.
    def initialize(ruby, specs = Dir["*.gemspec"]) = @files = specs.empty? ? [] : ruby.grep_v(SAMPLES)

    def unneeded = @files.select { |path| comment?(path) }
    def fix = unneeded.each { |path| File.write(path, File.read(path).sub(PATTERN, "")) }

    private

    # Only among the comments a file starts with: Ruby ignores it further down.
    def comment?(path) = File.foreach(path).take_while { |line| line.start_with?("#") || line.strip.empty? }.any? { |line| line.chomp == COMMENT }
  end
end
