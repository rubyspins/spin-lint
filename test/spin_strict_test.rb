require "minitest/autorun"
require "open3"
require "tmpdir"
require "fileutils"
require_relative "../lib/spin_lint/strict"

# Needs a compiler: SPINEL, or spinel on PATH.
class SpinStrictTest < Minitest::Test
  EXE = File.expand_path("../exe/spin-strict", __dir__)
  HEAD = "# frozen_string_literal: true\n# strict: true\n\n".freeze
  TWICE = "module Sample\n  def self.twice(x) = x + x\nend\n".freeze
  MIXED = "puts Sample.twice(1)\nputs Sample.twice(1.5)\n".freeze
  ONE = "puts Sample.twice(1)\n".freeze
  INTEGER = "module Sample\n  def self.twice: (Integer x) -> Integer\nend\n".freeze
  LOOSE = "module Sample\n  def self.twice: (_Number x) -> _Number\nend\ninterface _Number\n  def +: (_Number) -> _Number\nend\n".freeze

  # On CI the tests' own projects are no pull requests.
  def setup = ENV.delete("GITHUB_BASE_REF")

  # Files: the library, its signatures, and the program that uses it.
  def project(lib, sig, app)
    Dir.mktmpdir do |dir|
      Dir.chdir(File.realpath(dir)) do
        FileUtils.mkdir_p(%w[lib sig])
        File.write("lib/sample.rb", lib)
        File.write("sig/sample.rbs", sig)
        File.write("app.rb", "require_relative \"lib/sample\"\n#{app}")
        yield
      end
    end
  end

  def strict(*args)
    out, status = Open3.capture2e(EXE, *args, "app.rb")
    [status.exitstatus, out]
  end

  def check(lib, sig, app, *args) = project(lib, sig, app) { strict(*args) }

  def assert_passes(answer, accepted = nil)
    assert_equal 0, answer.first, answer.last
    assert_includes answer.last, accepted if accepted
  end

  def assert_refused(answer, *texts)
    assert_equal 1, answer.first, answer.last
    texts.each { |text| assert_includes answer.last, text }
  end

  def test_one_type_passes = assert_passes(check(HEAD + TWICE, INTEGER, ONE), "0 errors in 1 strict files")
  def test_a_file_without_the_comment_is_left_alone = assert_passes(check(TWICE, LOOSE, MIXED), "0 strict files")

  def test_two_types_are_refused_with_code_reasons_and_advice
    assert_refused(check(HEAD + TWICE, LOOSE, MIXED), "lib/sample.rb:5: error [strict/widened-parameter]",
      "  def self.twice(x) = x + x\n                 ^\n", "app.rb:2", "app.rb:3", "passed Float", "Different types meet here.", "strict/dynamic-call")
  end

  def test_declared_untyped_is_accepted_and_counted_but_not_what_is_done_with_it
    answer = check(HEAD + TWICE, "module Sample\n  def self.twice: (untyped x) -> untyped\nend\n", MIXED)
    assert_refused(answer, "strict/dynamic-call", "2 declared")
    refute_includes answer.last, "strict/widened"
  end

  GUARD = "module Sample\n  def self.kind(x)\n    y = x\n    y.is_a?(Integer) ? 1 : 2\n  end\nend\n".freeze
  KINDS = "puts Sample.kind(1)\nputs Sample.kind(\"a\")\n".freeze

  def test_a_type_test_on_a_declared_value_is_accepted
    assert_passes(check(HEAD + GUARD, "module Sample\n  def self.kind: (untyped x) -> Integer\nend\n", KINDS), "1 guard")
  end

  def test_a_type_test_on_an_accident_is_refused
    assert_refused(check(HEAD + GUARD, "module Sample\n  def self.kind: (_Any x) -> Integer\nend\ninterface _Any\nend\n", KINDS), "`.is_a?`")
  end

  def test_a_variable_with_two_values_is_not_followed
    code = "module Sample\n  def self.kind(x)\n    y = x\n    y = [1, \"a\"][ARGV.size] if ARGV.size < 2\n    y.is_a?(Integer) ? 1 : 2\n  end\nend\n"
    assert_refused(check(HEAD + code, "module Sample\n  def self.kind: (untyped x) -> Integer\nend\n", KINDS), "`.is_a?`")
  end

  def test_an_item_of_a_declared_list_may_be_tested
    code = "module Sample\n  def self.count(list)\n    n = 0\n    list.each { |item| n += 1 unless item.nil? }\n    n\n  end\nend\n"
    assert_passes(check(HEAD + code, "module Sample\n  def self.count: (Array[untyped] list) -> Integer\nend\n", "puts Sample.count([1, nil, \"a\"])\n"), "guard")
  end

  def test_an_item_that_is_declared_nilable_may_be_tested
    code = "module Sample\n  def self.count(list)\n    item = list[0]\n    item.nil? ? 0 : 1\n  end\nend\n"
    assert_passes(check(HEAD + code, "module Sample\n  def self.count: (Array[String?] list) -> Integer\nend\n", "puts Sample.count([\"a\", nil])\n"))
  end

  def test_a_list_of_objects_is_accepted
    code = "class Tea\nend\n\nmodule Sample\n  def self.teas = [Tea.new, Tea.new].reverse\nend\n"
    assert_passes(check(HEAD + code, "class Tea\nend\nmodule Sample\n  def self.teas: () -> Array[Tea]\nend\n", "puts Sample.teas.length\n"))
  end

  def test_an_allowance_needs_a_reason
    line = "  def self.twice(x) = x + x"
    allowed = (HEAD + TWICE).sub(line, "  # strict: allow a few numbers\n#{line}")
    assert_passes(check(allowed, LOOSE, MIXED), "allowed")
    assert_refused(check(allowed.sub(" a few numbers", ""), LOOSE, MIXED))
  end

  def test_an_allowance_on_a_line_of_code_does_not_reach_the_next_one
    assert_refused(check(HEAD + TWICE.sub("Sample\n", "Sample # strict: allow a module\n"), LOOSE, MIXED))
  end

  def test_public_methods_need_a_signature
    code = "module Sample\n  def self.twice(x) = half(x) * 4\n  def self.half(x) = x / 2\n  private_class_method :half\n\n  class Hidden\n    def a = 1\n  end\n  private_constant :Hidden\nend\n"
    assert_passes(check(HEAD + code, INTEGER, ONE))
    assert_refused(check(HEAD + code, "module Sample\nend\n", ONE), "[strict/missing-signature]", "`Sample.twice`")
  end

  # The public methods of a file that sig/ lacks. Needs no compiler.
  def unsigned(code, sig)
    Dir.mktmpdir do |dir|
      File.write("#{dir}/a.rbs", sig)
      signatures = SpinLint::Strict::Signatures.new([dir])
      SpinLint::Strict::Source.new("a.rb", code).methods.select(&:public?).reject { |method| signatures.declared?(method) }.map(&:full_name)
    end
  end

  def test_other_names_of_a_method_need_a_signature
    code = "class A\n  def x = 1\n  alias y x\n  alias_method :z, :x\n  private def h = 1\n  alias i h\nend\n"
    assert_equal %w[A#y A#z], unsigned(code, "class A\n  def x: () -> Integer\nend\n")
    assert_empty unsigned(code, "class A\n  def x: () -> Integer\n  alias y x\n  alias z x\nend\n")
  end

  def test_module_function_makes_class_methods
    sig = "module M\n  def self.x: () -> Integer\nend\n"
    assert_empty unsigned("module M\n  module_function\n  def x = 1\n  private\n  def y = 1\nend\n", sig)
    assert_empty unsigned("module M\n  def x = 1\n  module_function :x\nend\n", sig)
    assert_equal %w[M#x], unsigned("module M\n  module_function def x = 1\n  public :x\nend\n", sig)
    assert_equal %w[M.x], unsigned("module M\n  module_function\n  def x = 1\nend\n", "module M\nend\n")
  end

  def test_the_readers_of_a_struct_or_data_need_a_signature
    assert_equal %w[E#n], unsigned("E = Struct.new(:n)\n", "class E\nend\n")
    assert_equal %w[E#y E#n], unsigned("E = Data.define(:n) do\n  def y = 1\nend\n", "class E\nend\n")
    assert_equal %w[E#n], unsigned("class E < ::Struct.new(:n, keyword_init: true)\nend\n", "class E\nend\n")
    assert_empty unsigned("E = Struct.new(:n)\n", "class E\n  attr_accessor n: Integer\nend\n")
  end

  def test_a_class_with_a_leading_double_colon_is_at_the_top_level
    assert_empty unsigned("module A\n  class ::B\n    def x = 1\n  end\nend\n", "class B\n  def x: () -> Integer\nend\n")
  end

  def test_a_file_nobody_loads_is_refused
    project(HEAD + TWICE, INTEGER, ONE) do
      File.write("lib/other.rb", "#{HEAD}OTHER = 1\n")
      assert_refused(strict, "lib/other.rb:1: error [strict/unchecked-file]")
    end
  end

  def test_a_malformed_comment_is_refused
    ["true extra", "yes", ""].each do |value|
      assert_refused(check("# strict: #{value}\n\n#{TWICE}", INTEGER, ONE), "[strict/invalid-comment]")
    end
    assert_passes(check("#{TWICE}# strict: true extra\n", INTEGER, ONE))
  end

  def test_a_method_that_only_another_entry_calls_is_checked_there
    project(HEAD + TWICE, LOOSE, ONE) do
      File.write("idle.rb", "require_relative \"lib/sample\"\nputs 1\n")
      assert_passes(strict("idle.rb"))
    end
  end

  def test_the_todo_file_accepts_the_old_and_refuses_the_new
    project(TWICE, LOOSE, MIXED) do
      assert_passes(strict("--todo"))
      File.write("lib/sample.rb", "\n\n#{TWICE}")
      assert_passes(strict)
      File.write("lib/sample.rb", "#{TWICE}module Sample\n  def self.half(x) = x / 2\nend\n")
      File.write("app.rb", "puts Sample.half(4)\nputs Sample.half(4.5)\n", mode: "a")
      status, out = strict
      assert_equal 1, status
      assert_includes out, "`Sample.half`"
      refute_includes out, "`Sample.twice`"
    end
  end

  def git(*args) = system("git", "-c", "user.name=t", "-c", "user.email=t@example.com", *args, out: File::NULL, exception: true)

  def commit
    git("add", "-A")
    git("commit", "-qm", "x")
  end

  def test_strict_mode_is_not_removed_unnoticed
    project(HEAD + TWICE, INTEGER, ONE) do
      git("init", "-q", "-b", "main")
      commit
      File.write("lib/sample.rb", TWICE)
      assert_passes(strict)
      assert_refused(strict("--base", "main"), "[strict/removed]")
      File.write("lib/sample.rb", "# strict: false\n#{TWICE}")
      assert_refused(strict("--base", "main"), "[strict/removed]")
      File.write("lib/sample.rb", "# strict: false\n# strict: allow it holds any value\n#{TWICE}")
      assert_passes(strict("--base", "main"))
    end
  end

  def test_a_pull_request_on_ci_is_compared_with_its_base
    project(HEAD + TWICE, INTEGER, ONE) do
      git("init", "-q", "-b", "main")
      commit
      system("git", "clone", "-q", "--depth=1", "file://#{Dir.pwd}", "clone", exception: true)
      Dir.chdir("clone") do
        git("update-ref", "-d", "refs/remotes/origin/main")
        File.write("lib/sample.rb", TWICE)
        ENV["GITHUB_BASE_REF"] = "main"
        assert_refused(strict, "[strict/removed]")
      ensure
        ENV.delete("GITHUB_BASE_REF")
      end
    end
  end

  def test_a_value_from_a_library_is_converted_where_it_comes_in
    Dir.mktmpdir do |library|
      File.write(File.join(library, "rows.rb"), "module Rows\n  def self.first = [1, \"a\"][ARGV.size]\nend\n")
      code = "module Sample\n  def self.show = text(Rows.first)\n  def self.text(x) = x.to_s\nend\n"
      sig = "module Sample\n  def self.show: () -> String\n  def self.text: (_Any x) -> String\nend\ninterface _Any\nend\n"
      project(HEAD + code, sig, "puts Sample.show\n") do
        File.write("app.rb", "require \"rows\"\n#{File.read("app.rb")}")
        out, status = Open3.capture2e(EXE, "app.rb", "--", "-I", library)
        assert_refused([status.exitstatus, out], "It is already dynamic in the library. Convert it at lib/sample.rb:5")
      end
    end
  end

  def test_a_renamed_file_is_followed_and_a_deleted_one_is_no_loss
    project(HEAD + TWICE, INTEGER, ONE) do
      File.write("lib/gone.rb", "#{HEAD}GONE = 1\n")
      git("init", "-q", "-b", "main")
      commit
      git("rm", "-q", "lib/gone.rb")
      git("mv", "lib/sample.rb", "lib/twice.rb")
      File.write("lib/twice.rb", File.read("lib/twice.rb").sub("# strict: true\n", ""))
      File.write("app.rb", "require_relative \"lib/twice\"\n#{ONE}")
      out = strict("--base", "main")
      assert_refused(out, "lib/twice.rb:1: error [strict/removed]", "1 errors")
    end
  end

  def test_the_todo_file_does_not_grow
    project(TWICE, LOOSE, MIXED) do
      assert_passes(strict("--todo"))
      git("init", "-q", "-b", "main")
      commit
      File.write("lib/sample.rb", "#{TWICE}module Sample\n  def self.half(x) = x / 2\nend\n")
      File.write("app.rb", "puts Sample.half(4)\nputs Sample.half(4.5)\n", mode: "a")
      assert_passes(strict("--todo"))
      assert_refused(strict("--base", "main"), "[strict/todo-grew]")
    end
  end

  def test_a_method_that_no_entry_calls_is_reported
    code = HEAD + TWICE.sub(/^end/, "  def self.idle(x) = x.to_s\nend")
    sig = INTEGER.sub(/^end/, "  def self.idle: (Integer x) -> String\nend")
    assert_passes(check(code, sig, ONE), "1 methods were not checked")
    assert_includes check(code, sig, ONE, "--report").last, "lib/sample.rb:6: Sample.idle"
    refute_includes check(code, sig, "#{ONE}puts Sample.idle(1)\n").last, "not checked"
  end

  # The compiler's answer about lib/sample.rb, written out: the released Spinel doesn't give these notes yet.
  def answer(methods, diagnostics = [], codegen = [])
    types = methods.map { |line, name, more| { "file" => "lib/sample.rb", "line" => line, "col" => 2, "kind" => "DefNode", "name" => name, **more } }
    { "types" => types, "diagnostics" => diagnostics.map { |record| { "file" => "lib/sample.rb", "col" => 17, **record } }, "codegen" => codegen }
  end

  def checker(code, *answers)
    project(code, "", "") { yield SpinLint::Strict::Checker.new(["lib/sample.rb"], SpinLint::Strict::Signatures.new([]), answers) }
  end

  IDLE = { "compiled" => false }.freeze
  EACH = "module Sample\n  def self.each(x) = yield(x.to_s)\n  def self.used(x) = x.to_s\nend\n".freeze

  def test_the_compiler_says_which_methods_it_left_out
    spliced = [{ "file" => "app.rb", "line" => 1, "name" => "each", "dispatch" => "direct", "kind" => "CallNode" }]
    checker(EACH, answer([[2, "each", IDLE], [3, "used", {}]], [], spliced)) do |checker|
      assert_equal ["lib/sample.rb:2: Sample.each"], checker.unreached(["lib/sample.rb"])
    end
    checker(EACH, answer([[2, "each", IDLE], [2, "each", {}], [3, "used", {}]])) { |checker| assert_empty checker.unreached(["lib/sample.rb"]) }
    used = answer([[2, "each", {}], [3, "used", {}]])
    used["types"] << { "file" => "other.rb", "line" => 1, "col" => 0, "kind" => "DefNode", "name" => "idle", "compiled" => false }
    checker(EACH, used) { |checker| assert_empty checker.unreached(["lib/sample.rb"]) }
  end

  WIDE = { "line" => 3, "slot" => "param", "method" => "used", "param" => "x" }.freeze

  def test_an_entry_that_left_a_method_out_does_not_vouch_for_it
    unbound = answer([[2, "each", IDLE], [3, "used", {}]], [{ **WIDE, "why" => [{ "role" => "rule", "note" => "never bound: no call site gives it a type" }] }])
    checker(EACH, unbound, answer([[2, "each", {}], [3, "used", IDLE]])) { |checker| assert(checker.findings.any? { |found| found.rule == "strict/widened-parameter" }) }
    checker(EACH, unbound, answer([[2, "each", IDLE], [3, "used", {}]])) { |checker| assert(checker.findings.none? { |found| found.rule == "strict/widened-parameter" }) }
  end

  def test_the_compiler_says_which_slot_is_declared_dynamic
    declared = { "role" => "rule", "note" => "declared: the type in the signature is boxed" }
    passed = { "file" => "app.rb", "line" => 1, "role" => "passed", "rbs" => "untyped", "note" => "" }
    { [declared] => "declared", [passed, declared] => "error" }.each do |why, status|
      checker(EACH, answer([[3, "used", {}]], [{ **WIDE, "why" => why }])) do |checker|
        assert_equal(status, checker.findings.find { |found| found.rule == "strict/widened-parameter" }.status)
      end
    end
  end

  def test_a_method_that_yields_is_checked_where_it_is_called
    code = "module Sample\n  def self.twice(x)\n    return x + x if block_given?\n\n    raise \"no block\"\n    yield x\n  end\nend\n"
    sig = "module Sample\n  def self.twice: (Integer x) { (Integer) -> Integer } -> Integer\nend\n"
    refute_includes check(HEAD + code, sig, "puts Sample.twice(1) { |n| n }\n").last, "not checked"
  end

  def test_the_todo_cannot_trade_an_old_finding_for_a_new_one
    project(TWICE, LOOSE, MIXED) do
      assert_passes(strict("--todo"))
      git("init", "-q", "-b", "main")
      commit
      File.write("lib/sample.rb", TWICE.gsub("twice", "double"))
      File.write("sig/sample.rbs", LOOSE.gsub("twice", "double"))
      File.write("app.rb", File.read("app.rb").gsub("twice", "double"))
      assert_passes(strict("--todo"))
      assert_refused(strict("--base", "main"), "[strict/todo-grew]", "Sample.double")
    end
  end

  def test_renaming_a_file_does_not_grow_the_todo
    project(TWICE, LOOSE, MIXED) do
      assert_passes(strict("--todo"))
      git("init", "-q", "-b", "main")
      commit
      git("mv", "lib/sample.rb", "lib/twice.rb")
      File.write("app.rb", File.read("app.rb").sub("lib/sample", "lib/twice"))
      assert_passes(strict("--todo"))
      assert_passes(strict("--base", "main"))
    end
  end

  def test_invalid_todo_is_a_configuration_error
    project(TWICE, LOOSE, MIXED) do
      ["- bad", "key: -1", "key: false", "["].each do |yaml|
        File.write(".strict_todo.yml", yaml)
        status, out = strict
        assert_equal 2, status, out
        assert_includes out, "spin-strict: .strict_todo.yml"
      end
    end
  end

  def test_an_instance_signature_does_not_cover_a_class_method
    assert_refused(check(HEAD + TWICE, INTEGER.sub("self.", ""), ONE), "strict/missing-signature", "Sample.twice")
  end

  def test_extend_self_exposes_instance_methods_on_the_module
    lib = TWICE.sub("def self.", "extend self\n  def ")
    assert_passes(check(HEAD + lib, INTEGER, ONE))
  end

  def test_conflicting_switches_cannot_silently_disable_checks
    assert_refused(check("# strict: false\n#{HEAD}#{TWICE}", INTEGER, ONE), "strict/invalid-comment")
  end

  def test_indented_directive_is_protected_by_base
    project("  # strict: true\n#{TWICE}", INTEGER, ONE) do
      git("init", "-q", "-b", "main")
      commit
      File.write("lib/sample.rb", TWICE)
      assert_refused(strict("--base", "main"), "strict/removed")
    end
  end

  def test_a_bad_entry_is_refused_in_either_order
    project(HEAD + TWICE, LOOSE, ONE) do
      File.write("mixed.rb", File.read("app.rb") + MIXED)
      assert_refused(strict("mixed.rb"), "strict/dynamic-call")
      File.write("app.rb", File.read("mixed.rb"))
      File.write("mixed.rb", "require_relative \"lib/sample\"\n#{ONE}")
      assert_refused(strict("mixed.rb"), "strict/dynamic-call")
    end
  end

  def inferred_parameter(type, notes = [])
    spot = { "file" => "lib/sample.rb", "line" => 5, "col" => 17 }
    {
      "types" => [spot.merge("kind" => "RequiredParameterNode", "rbs" => type)],
      "diagnostics" => [spot.merge("slot" => "param", "param" => "x", "why" => notes)],
      "codegen" => []
    }
  end

  def test_one_entry_cannot_mask_a_widened_slot_in_another
    project(HEAD + TWICE, LOOSE, ONE) do
      sig = SpinLint::Strict::Signatures.new(["sig"])
      [inferred_parameter("Array[Tea]"), inferred_parameter("untyped")].permutation do |entries|
        findings = SpinLint::Strict::Checker.new(["lib/sample.rb"], sig, entries).findings
        assert_equal ["error"], findings.map(&:status)
      end
    end
  end

  def test_an_unbound_parameter_does_not_hide_other_findings_in_the_method
    project(HEAD + TWICE, LOOSE, ONE) do
      sig = SpinLint::Strict::Signatures.new(["sig"])
      idle = inferred_parameter("untyped", [{ "note" => "never bound" }])
      idle["codegen"] << { "file" => "lib/sample.rb", "line" => 5, "col" => 22, "kind" => "CallNode", "name" => "+", "dispatch" => "boxed" }
      active = inferred_parameter("Integer").merge("diagnostics" => [])
      findings = SpinLint::Strict::Checker.new(["lib/sample.rb"], sig, [idle, active]).findings
      assert_equal ["strict/dynamic-call"], findings.map(&:rule)
    end
  end

  def test_report_and_suggest
    assert_match(%r{Strict files +1 / 1$}, check(HEAD + TWICE, INTEGER, ONE, "--report").last)
    assert_equal [0, "lib/sample.rb\n"], check(TWICE, INTEGER, ONE, "--suggest")
    assert_equal [0, ""], check(TWICE, LOOSE, MIXED, "--suggest")
  end

  def test_a_signature_that_the_code_contradicts_stops_the_check
    project(HEAD + TWICE, INTEGER, "puts Sample.twice(1.5)\n") { assert_equal 2, strict.first }
  end

  def test_problems_that_are_not_findings_exit_with_2
    project(HEAD + TWICE, INTEGER, "def broken(\n") { assert_equal 2, strict.first }
    project(HEAD + TWICE, INTEGER, ONE) do
      assert_equal 2, strict("--wrong").first
      assert_equal 2, strict("--base", "nowhere").first
    end
  end
end
