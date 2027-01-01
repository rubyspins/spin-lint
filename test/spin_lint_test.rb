require "minitest/autorun"
require "open3"
require "tmpdir"
require_relative "../lib/spin_lint"

class SpinLintTest < Minitest::Test
  EXE = File.expand_path("../exe/spin-lint", __dir__)
  ROOT = File.expand_path("..", __dir__)
  HEAD = "# frozen_string_literal: true\n\n"

  REFUSED = {
    "Layout/SpaceInsideHashLiteralBraces" => "OPTIONS = {a: 1}\n",
    "Style/StringLiterals" => "NAME = 'sample'\n",
    "Style/ModuleFunction" => "module Sample\n  module_function\n\n  def name = 1\nend\n",
    "Style/TrailingCommaInArrayLiteral" => "LIST = [\n  1,\n  2,\n]\n",
    "Style/TrailingCommaInHashLiteral" => "LIST = {\n  a: 1,\n  b: 2,\n}\n",
    "Style/IfUnlessModifier" => "if ARGV.empty?\n  puts 1\nend\n",
    "Style/EndlessMethod" => "def name\n  1\nend\n",
    "Style/HashSyntax" => "id = 1\np({ id: id })\n"
  }.freeze

  def test_accepts_the_house_style
    code = <<~RUBY
      module Sample
        extend self

        def name = "sample"
        def self.pair(id, name) = { id:, name: }

        def pick(list)
          return if list.empty?

          list.first
        end
      end
    RUBY
    code = code.sub("  def pick", "  #: (Array[Integer]) -> Integer?\n  def pick")
    out, status = lint(code)

    assert_equal 0, status, out
    assert_includes out, "spin-lint: ok"
  end

  def test_refuses_the_rest
    in_project("") do
      REFUSED.each_with_index { |(_, code), i| File.write("lib/refused#{i}.rb", HEAD + code) }
      out, status = run_lint

      assert_equal 1, status
      REFUSED.each_with_index { |(cop, _), i| assert_match(/refused#{i}\.rb:.*#{cop}/, out) }
    end
  end

  def test_fixes_what_it_safely_can
    in_project("NAME = 'sample'\n") do
      _, status = run_lint("-a")

      assert_equal 0, status
      assert_equal "NAME = \"sample\"\n", File.read("lib/sample.rb")
    end
  end

  def test_refuses_the_frozen_literal_comment
    in_gem do
      File.write("exe/run", "#!/usr/bin/env ruby\n#{HEAD}puts 1\n")
      out, status = run_lint

      assert_equal 1, status, out
      assert_match(%r{-a removes: .*exe/run.*test/sample_test\.rb}, out)
      assert_includes out, "failed: frozen literals"
      assert_equal 0, run_lint("-a").last
      assert_equal "#!/usr/bin/env ruby\nputs 1\n", File.read("exe/run")
      assert_equal "puts 1\n", File.read("test/sample_test.rb")
      refute_includes run_lint.first, "frozen literals"
    end
  end

  def test_reads_utf8_without_a_locale
    in_gem do
      File.write("lib/bare.rb", "#{HEAD}# 将棋 é\nputs \"将棋\"\n")
      out, status = run_lint("-a", env: { "LC_ALL" => "C", "LANG" => nil })

      assert_equal 0, status, out
      assert_equal "# 将棋 é\nputs \"将棋\"\n", File.read("lib/bare.rb", encoding: "UTF-8")
    end
  end

  def test_samples_may_have_the_comment_or_not
    in_gem do
      run_lint("-a")
      Dir.mkdir("examples")
      File.write("examples/with.rb", "#{HEAD}puts 1\n")
      File.write("examples/without.rb", "puts 1\n")
      out, status = run_lint

      assert_equal 0, status
      refute_includes out, "frozen literals"
    end
  end

  def test_refuses_it_in_an_app_too
    in_project("") do
      assert_equal 0, run_lint.last
      File.write("lib/commented.rb", "#{HEAD}puts 1\n")

      assert_equal [1, 0], [run_lint.last, run_lint("-a").last]
      assert_equal "puts 1\n", File.read("lib/commented.rb")
    end
  end

  def test_fixing_keeps_inline_signatures
    code = "module Sample\n  #: (Integer) -> Integer\n  def self.pick(id) = id\nend\n"
    in_project(code) do
      run_lint("-a")

      assert_equal code, File.read("lib/sample.rb")
    end
  end

  def test_todo_accepts_what_is_there_but_nothing_new
    smelly = "class Sample\n  def pick(flag = true) = flag ? 1 : 2\nend\n"
    in_project(smelly) do
      File.write(".rubocop.yml", "inherit_mode:\n  merge: [Exclude]\n", mode: "a")
      _, before = run_lint
      run_lint("--todo")
      out, after = run_lint

      assert_equal [1, 0], [before, after], out
      assert_includes File.read(".reek_todo.yml"), "Sample#pick"
      File.write("lib/other.rb", smelly.sub("Sample", "Other"))

      assert_equal 1, run_lint.last
    end
  end

  def test_own_reek_rules_are_added_to_the_shared_ones
    in_project("") do
      File.write(".reek.yml", "detectors:\n  LongParameterList:\n    exclude: [Sample]\n")

      assert_equal({ "max_params" => 5, "exclude" => ["Sample"] }, SpinLint::ReekConfig.new.to_h["detectors"]["LongParameterList"])
    end
  end

  def test_reek_skips_excluded_paths
    in_project("module Sample\n  def self.pick(flag = true) = flag\nend\n") do
      File.write(".rubocop.yml", "Style/OptionalBooleanParameter:\n  Enabled: false\n", mode: "a")
      before = run_lint.last
      File.write(".reek.yml", "exclude_paths: [lib]\n")

      assert_equal [1, 0], [before, run_lint.last]
    end
  end

  def test_skips_vendored_files
    in_project("") do
      FileUtils.mkdir_p("vendor/bundle")
      File.write("vendor/bundle/run.sh", "#!/bin/sh\ncd $1\n")

      refute_includes run_lint.first, "shellcheck"
    end
  end

  def test_every_linter_skips_what_rubocop_excludes
    in_project("") do
      FileUtils.mkdir_p("stock/bin")
      File.write("stock/bin/run", "#!/bin/sh\ncd $1\n")
      before = run_lint.first
      File.write(".rubocop.yml", "AllCops:\n  Exclude: [stock/**/*]\n", mode: "a")

      assert_includes before, "== shellcheck"
      refute_includes run_lint.first, "== shellcheck"
    end
  end

  def test_a_missing_tool_fails_only_in_ci
    in_project("") do
      File.write("run.sh", "#!/bin/sh\necho hi\n")
      git = File.dirname(`which git`.strip)
      Dir.mkdir("path")
      File.symlink(File.join(git, "git"), "path/git")
      path = File.join(Dir.pwd, "path")

      assert_equal 0, run_lint(env: { "PATH" => path, "CI" => nil }).last
      out, status = run_lint(env: { "PATH" => path, "CI" => "true" })

      assert_equal 1, status
      assert_includes out, "shellcheck is not installed"
    end
  end

  def test_clint_configs_keep_the_shared_rules
    in_project("") do
      shared = File.read(File.join(ROOT, "config/clint.config.json"))
      File.write("clint.config.json", shared)

      assert_equal 0, run_lint.last
      File.write("clint.config.json", shared.sub('"error"', '"off"'))

      assert_includes run_lint.first, "not the shared rules: clint.config.json"
    end
  end

  private

  def lint(code) = in_project(code) { run_lint }

  def in_project(code)
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        system("git", "init", "-q")
        Dir.mkdir("lib")
        File.write("lib/sample.rb", code.empty? ? "puts 1\n" : code)
        File.write(".rubocop.yml", "inherit_from: #{ROOT}/config/rubocop.yml\n")
        File.write(".ruby-version", "4.0\n")
        yield
      end
    end
  end

  # Ships lib/ and exe/. The test has the comment.
  def in_gem
    in_project("") do
      %w[exe test].each { |dir| Dir.mkdir(dir) }
      File.write("exe/run", "#!/usr/bin/env ruby\nputs 1\n")
      File.chmod(0o755, "exe/run")
      File.write("lib/bare.rb", "puts 1\n")
      File.write("test/sample_test.rb", "#{HEAD}puts 1\n")
      File.write("sample.gemspec", <<~RUBY)
        Gem::Specification.new do |spec|
          spec.name = "sample"
          spec.version = "1.0.0"
          spec.authors = ["x"]
          spec.summary = "x"
          spec.required_ruby_version = ">= 3.4"
          spec.metadata = { "rubygems_mfa_required" => "true" }
          spec.files = Dir["{lib,exe}/**/*"]
        end
      RUBY
      yield
    end
  end

  def run_lint(*, env: {})
    out, status = Open3.capture2e(env, RbConfig.ruby, EXE, *)
    [out, status.exitstatus]
  end
end
