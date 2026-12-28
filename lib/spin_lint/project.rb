# frozen_string_literal: true

require "open3"
require "yaml"

module SpinLint
  # The files of the current directory that each linter checks.
  class Project
    OTHERS = %r{(?:\A|/)(?:vendor|node_modules)/} # CI installs gems into vendor/bundle
    SHELL = /\A#!.*\b(?:ba|da)?sh\b/

    # What RuboCop would check, so its Exclude list counts for reek, flay and debride too.
    def ruby = @ruby ||= Tools.capture("rubocop", "-L").lines(chomp: true)

    # Specs are lists of cases: only RuboCop reads them.
    def code = ruby.grep(/\.rb\z/).grep_v(%r{(?:\A|/)(?:spec|test)/})
    def shell = files.select { |path| path.match?(/\.(?:ba)?sh\z/) || (File.extname(path).empty? && shell_script?(path)) }
    def workflows = files.grep(%r{\A\.github/workflows/[^/]+\.ya?ml\z})
    # Not .js.erb or .txt.erb.
    def templates = files.grep(%r{(?:\A|/)[^/.]+(?:\.html)?\.erb\z})
    def clint_configs = files.grep(%r{(?:\A|/)clint\.config\.json\z})

    private

    def files
      @files ||= Open3.capture2("git", "ls-files", "-z", "--cached", "--others", "--exclude-standard").first
        .split("\0").grep_v(OTHERS).select { |path| File.file?(path) && !excluded?(path) }
    end

    # The project's own Exclude list for RuboCop counts for every linter.
    def excluded?(path) = excludes.any? { |glob| File.fnmatch?(glob, path, File::FNM_PATHNAME | File::FNM_DOTMATCH) }

    def excludes = @excludes ||= (File.file?(".rubocop.yml") && YAML.load_file(".rubocop.yml").dig("AllCops", "Exclude")) || []

    def shell_script?(path) = File.open(path, "rb") { |file| file.gets.to_s.match?(SHELL) }
  end
end
