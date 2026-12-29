# frozen_string_literal: true

module SpinLint
  module Strict
    # Applies the rules of strict mode to a project's files, with what the compiler inferred for each entry.
    class Checker
      GUARDS = %w[is_a? kind_of? instance_of? nil?].freeze
      VOID = "It is declared void, but its last value is still returned. End it with nil."
      CONTAINER = /\A(?:Array|Hash)\[/

      attr_reader :sources, :unchecked

      # files: the Ruby files to look at, relative to the current directory.
      def initialize(files, signatures, answers)
        @sources = files.to_h { |file| [file, Source.new(file)] }
        @signatures = signatures
        @entries = answers.map { |answer| Entry.new(answer, @sources) }
        @unchecked = files.reject { |file| @entries.any? { |entry| entry.loaded?(file) } }
        @origins = {}
      end

      def strict = @sources.select { |_, source| source.strict? }.keys

      # Methods with calls in them of which no entry's program has one: nothing is known about those, so a file is not proven clean.
      def unreached(files)
        files.flat_map do |file|
          idle = @sources[file].methods.select { |method| method.calls? && !reached?(file, method) }
          idle.map { |method| "#{file}:#{method.lines.begin}: #{method.full_name}" }
        end
      end

      # Everything found, in strict files and others.
      def findings
        @findings ||= (inferred + written).each { |finding| accept(finding) }.sort_by { |finding| [finding.file, finding.line, finding.col] }
      end

      private

      # A method that one entry never calls has no types there. That counts only if no other entry calls it.
      def inferred
        found = @entries.flat_map { |entry| entry.findings.reject { |finding| entry.idle?(finding) && called?(finding) } }
        found.uniq { |finding| [finding.key, finding.line, finding.col] }
      end

      def reached?(file, method) = @entries.any? { |entry| entry.reaches?(file, method) }
      def called?(finding) = @entries.any? { |entry| entry.calls?(finding) }

      # The rules that need no compiler.
      def written
        @sources.flat_map do |file, source|
          bad = source.bad_switches.map { |line, value| comment(file, line, value) }
          bad << unloaded(file) if source.strict? && @unchecked.include?(file)
          bad + source.methods.select(&:public?).reject { |method| @signatures.declared?(method) }.map { |method| unsigned(file, method) }
        end
      end

      def comment(file, line, value)
        Finding.new("strict/invalid-comment", file, line, 0, nil, "", value, "`# strict: #{value}` is neither true nor false",
          "Write `# strict: true`. A reason goes on its own line: `# strict: allow REASON`.", [], "error")
      end

      def unloaded(file)
        Finding.new("strict/unchecked-file", file, 1, 0, nil, "", "", "no checked entry loads this file",
          "Name an entry that requires it.", [], "error")
      end

      def unsigned(file, method)
        place = method.node.location
        Finding.new("strict/missing-signature", file, place.start_line, place.start_column, nil, method.full_name, method.name,
          "`#{method.full_name}` is public and has no signature", "Declare it in sig/, or make it private.", [], "error")
      end

      def accept(finding)
        return if finding.comment?

        source = @sources[finding.file]
        finding.status = "allowed" if source.allowed?(finding.line)
        case finding.rule
        when *WIDENED then widened(source, finding)
        when DYNAMIC_CALL then finding.status = "guard" if guard?(source, finding)
        end
      end

      def widened(source, finding)
        method = source.method_at(finding.line)
        return unless method

        returned = finding.rule == "strict/widened-return"
        finding.advice = VOID if returned && @signatures.void?(method)
        declared = returned ? @signatures.dynamic_return?(method) : @signatures.dynamic_parameter?(method, finding.name)
        finding.status = "declared" if declared
      end

      # A type test is how code stops being dynamic, so it is fine on a value declared so.
      def guard?(source, finding)
        return false unless GUARDS.include?(finding.name)

        method = source.method_at(finding.line)
        !method.nil? && !finding.node.nil? && origin(source, method).declared?(finding.node.receiver)
      end

      def origin(source, method) = @origins[method] ||= Origin.new(method, @signatures, source.methods)
    end

    # One entry's answer, for the files that are checked.
    class Entry
      def initialize(answer, sources)
        @sources = sources
        @paths = Hash.new { |known, path| known[path] = relative(path) }
        @types = ours(answer["types"])
        @diagnostics = ours(answer["diagnostics"])
        @sites = ours(answer["codegen"])
        @loaded = @types.to_h { |type| [@paths[type["file"]], true] }
        calls(answer["codegen"])
      end

      # The methods that calls anywhere in the program are bound to, and the names of those bound to none.
      def calls(sites)
        @called = sites.flat_map { |site| [site["callee"], *site["candidates"]] }.compact.uniq
        @spliced = sites.select { |site| site["dispatch"] == "direct" && !site["callee"] }.map { |site| site["name"] }.uniq
      end

      def loaded?(file) = @loaded.key?(file)

      # Something calls it, or a call in it was compiled. A method that yields is spliced into its caller, which then names no method.
      def reaches?(file, method)
        @called.include?(method.full_name) || placed[file].any? { |line| method.lines.cover?(line) } ||
          (method.yields? && @spliced.include?(method.name))
      end

      def idle?(finding) = idle.include?([finding.file, finding.place])
      def calls?(finding) = loaded?(finding.file) && !idle?(finding)
      def findings = @findings ||= widened + dynamic

      private

      def relative(path) = File.expand_path(path).delete_prefix("#{Dir.pwd}/")
      def ours(records) = records.select { |record| record["file"] && @sources.key?(@paths[record["file"]]) }

      # The lines with a call that the compiler placed.
      def placed
        @placed ||= @sites.select { |site| site["kind"] == "CallNode" }.group_by { |site| @paths[site["file"]] }
          .transform_values { |sites| sites.map { |site| site["line"] }.uniq }.tap { |lines| lines.default = [] }
      end

      def idle
        @idle ||= widened.select { |finding| finding.why.one? && finding.why.first["note"].to_s.match?(NEVER_CALLED) }
          .map { |finding| [finding.file, finding.place] }.uniq
      end

      def widened = @widened ||= @diagnostics.select { |record| record["slot"] }.map { |record| slot(record) }

      def dynamic = @sites.select { |site| site["kind"] == "CallNode" && site["dispatch"] == "boxed" }.map { |site| call(site) }

      def slot(record)
        parameter = record["slot"] == "param"
        type = inferred(record, parameter)
        name = parameter ? record["param"] : record["method"]
        what = parameter ? "parameter `#{name}` of `#{place(record)}` takes" : "`#{place(record)}` returns"
        finding = found(parameter ? WIDENED.first : WIDENED.last, record, name, "#{what} #{type.match?(Checker::CONTAINER) ? type : "any type"}",
          record["why"] || [])
        finding.status = "unavoidable" if type.match?(Checker::CONTAINER)
        finding
      end

      def call(site)
        finding = found(DYNAMIC_CALL, site, site["name"], "`.#{site["name"]}` in `#{place(site)}` is looked up at run time", [])
        finding.node = @sources[finding.file].call(*site.values_at("line", "col", "end_line", "end_col", "name"))
        finding
      end

      def found(rule, record, name, message, why)
        last = record["end_line"] == record["line"] ? record["end_col"] : nil
        Finding.new(rule, @paths[record["file"]], record["line"], record["col"], last, place(record), name, message, nil, why, "error")
      end

      def place(record) = @sources[@paths[record["file"]]].method_at(record["line"])&.full_name || "(top level)"

      # The type of the parameter, or what follows the last arrow of the method's signature.
      def inferred(record, parameter)
        spot = record.values_at("file", "line", "col")
        parameter ? parameter_types[spot].to_s : returns[spot].to_s[/.*-> (.*)/, 1].to_s
      end

      def parameter_types = @parameter_types ||= by_place("rbs") { |kind| kind.end_with?("ParameterNode") }
      def returns = @returns ||= by_place("signature") { |kind| kind == "DefNode" }

      def by_place(wanted) = @types.select { |type| yield type["kind"] }.to_h { |type| [type.values_at("file", "line", "col"), type[wanted]] }
    end
  end
end
