require_relative "lib/spin_lint/version"

Gem::Specification.new do |spec|
  spec.name = "spin-lint"
  spec.version = SpinLint::VERSION
  spec.authors = ["Ruby Spins contributors"]
  spec.homepage = "https://github.com/rubyspins/spin-lint"
  spec.summary = "The lint rules of Ruby Spins projects, and one command to check them."
  spec.description = "Shared RuboCop, reek and Civet clint rules, with a command that also runs shellcheck, actionlint and herb where they apply. " \
                     "spin-strict checks the files that say `# strict: true`."
  spec.license = "MIT"
  spec.metadata = {
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "source_code_uri" => spec.homepage,
    "rubygems_mfa_required" => "true"
  }
  spec.required_ruby_version = ">= 3.2"

  spec.files = Dir.glob("{lib,exe,config}/**/*", File::FNM_DOTMATCH, base: __dir__).select { |path| File.file?(File.join(__dir__, path)) } +
               %w[CHANGELOG.md LICENSE README.md]
  spec.bindir = "exe"
  spec.executables = %w[spin-lint spin-strict]

  spec.add_dependency "debride", "~> 1.13"
  spec.add_dependency "flay", "~> 2.13"
  spec.add_dependency "prism", ">= 1.9", "< 3"
  spec.add_dependency "rbs", ">= 3.6", "< 5"
  spec.add_dependency "reek", "~> 6.5"
  # A new minor version brings new rules (NewCops), so each one is a spin-lint release.
  spec.add_dependency "rubocop", "~> 1.93.0"
  spec.add_dependency "rubocop-performance", "~> 1.27.0"
end
