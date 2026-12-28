# frozen_string_literal: true

require "json"

module SpinLint
  # spin-lint [-a | --todo]
  class CLI
    USAGE = <<~TEXT
      spin-lint           check the project in the current directory
      spin-lint -a        fix what is safe to fix, then check
      spin-lint --todo    put what is left into .rubocop_todo.yml and .reek_todo.yml
    TEXT
    # For shellcheck itself and the one actionlint runs.
    SHELLCHECK = { "SHELLCHECK_OPTS" => "--severity=warning" }.freeze
    HERB = "@herb-tools/linter@0.12.0"
    REEK = %w[--force-exclusion -c].freeze # exclude_paths counts for files given by name too
    TODO_FLAGS = %w[--auto-gen-config --auto-gen-only-exclude --exclude-limit 10000 --no-offense-counts --no-auto-gen-timestamp].freeze

    def initialize(args)
      @args = args
      @project = Project.new
      @failed = []
    end

    def run
      case @args
      when [], ["-a"] then check
      when ["--todo"] then todo
      else
        puts USAGE
        @args.intersect?(%w[-h --help]) ? 0 : 2
      end
    rescue Error => e
      warn "spin-lint: #{e.message}"
      2
    end

    private

    def check
      ruby unless @project.ruby.empty?
      external("shellcheck", @project.shell)
      external("actionlint", @project.workflows)
      external("npx", @project.templates, "--yes", HERB, *herb_flags, label: "herb")
      clint
      puts @failed.empty? ? "spin-lint: ok" : "spin-lint: failed: #{@failed.join(", ")}"
      @failed.empty? ? 0 : 1
    end

    def ruby
      frozen_literals
      step("rubocop") { Tools.run("rubocop", *@args) }
      code = @project.code
      return if code.empty?

      step("reek") { ReekConfig.new.with_file { |config| Tools.run("reek", *REEK, config, *code) } }
      # Duplication and unused methods are hints: they never fail.
      report("flay") { Tools.run("flay", "-m", "25", *code) }
      report("debride") { puts Tools.capture("debride", *code).lines.grep(/\S/).first(60) }
    end

    def frozen_literals
      literals = FrozenLiterals.new(@project.ruby)
      literals.fix if @args == ["-a"]
      missing = literals.missing
      unneeded = literals.unneeded
      step("frozen literals") { puts "no #{FrozenLiterals::COMMENT} in #{missing.join(", ")}" } if missing.any?
      report("frozen literals") { puts "only shipped files need the comment, -a removes it: #{unneeded.join(", ")}" } if unneeded.any?
    end

    def external(tool, files, *flags, label: tool)
      return if files.empty?

      if Tools.installed?(tool)
        step(label) { system(SHELLCHECK, tool, *flags, *files) }
      elsif ENV["CI"]
        step(label) { puts "#{tool} is not installed" }
      else
        report(label) { puts "skipped: #{tool} is not installed" }
      end
    end

    # --force: herb skips templates named show.erb.
    def herb_flags
      own = File.file?(".herb.yml")
      ["--force", "--log-level", "error", "--no-timing", *(["-c", File.join(CONFIG, "herb/.herb.yml")] unless own)]
    end

    # clint has no shared configs, so each project's copy must keep these rules.
    def clint
      rules = JSON.parse(File.read(File.join(CONFIG, "clint.config.json")))["rules"]
      changed = @project.clint_configs.reject { |path| JSON.parse(File.read(path))["rules"] == rules }
      step("clint rules") { puts "not the shared rules: #{changed.join(", ")}" } if changed.any?
    end

    def todo
      Tools.run("rubocop", *TODO_FLAGS)
      code = @project.code
      return 0 if code.empty?

      ReekConfig.new([ReekConfig::OWN]).with_file do |config|
        ReekConfig.write_todo(JSON.parse(Tools.capture("reek", "--format", "json", *REEK, config, *code)))
      end
      0
    end

    def step(name) = report(name) { yield || @failed << name }

    def report(name)
      puts "== #{name}"
      $stdout.flush
      yield
    end
  end
end
