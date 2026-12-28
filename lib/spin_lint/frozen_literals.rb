# frozen_string_literal: true

module SpinLint
  # The frozen_string_literal comment belongs in the Ruby files a gem ships: whoever runs them may not
  # freeze literals. The gem's other files run with --enable-frozen-string-literal and need none.
  class FrozenLiterals
    COMMENT = "# frozen_string_literal: true"
    # Code to copy into a project of one's own, which decides for itself.
    SAMPLES = %r{\A(?:examples|templates)/}
    PATTERN = /^#{COMMENT}\n\n?/

    # ruby: the files RuboCop checks. specs: the project's gemspecs; an app has none.
    def initialize(ruby, specs = Dir["*.gemspec"])
      shipped = specs.flat_map { |path| (Gem::Specification.load(path) or raise Error, "can't load #{path}").files }
      @shipped, @others = specs.empty? ? [[], []] : ruby.grep_v(SAMPLES).partition { |path| shipped.include?(path) }
    end

    def missing = @shipped.reject { |path| comment?(path) }
    def unneeded = @others.select { |path| comment?(path) }

    def fix
      missing.each { |path| edit(path) { |text| text.sub(/\A(#!.*\n)?\n*/) { "#{Regexp.last_match(1)}#{COMMENT}\n\n" } } }
      unneeded.each { |path| edit(path) { |text| text.sub(PATTERN, "") } }
    end

    private

    # Only among the comments a file starts with: Ruby ignores it further down.
    def comment?(path) = File.foreach(path).take_while { |line| line.start_with?("#") || line.strip.empty? }.any? { |line| line.chomp == COMMENT }

    def edit(path) = File.write(path, yield(File.read(path)))
  end
end
