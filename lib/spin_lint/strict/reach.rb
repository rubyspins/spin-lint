module SpinLint
  module Strict
    # Which methods one entry's program compiles: the compiler's own word, or a guess from the calls when it doesn't say.
    class Reach
      # answer: the whole program. types and sites: its records of the checked files. paths: a record's file, as the project names it.
      def initialize(answer, types, sites, paths)
        @paths = paths
        @types = types.select { |type| type["kind"] == "DefNode" }
        @sites = sites
        @all = answer["codegen"]
        @told = answer["types"].any? { |type| type["compiled"] == false }
      end

      # A method that yields is spliced into its caller, which then names no method.
      def include?(file, method)
        return compiled.fetch([file, method.lines.begin, method.name], false) if told?

        called.include?(method.full_name) || placed[file].any? { |line| method.lines.cover?(line) } ||
          (method.yields? && spliced.include?(method.name))
      end

      # An older Spinel marks no method as left out.
      def told? = @told

      private

      # A module's method has a record for each class that includes it.
      def compiled
        @compiled ||= @types.group_by { |type| [@paths[type["file"]], type["line"], type["name"]] }
          .transform_values { |records| records.any? { |record| record["compiled"] != false } }
      end

      # The methods that calls anywhere in the program are bound to, and the names of those bound to none.
      def called = @called ||= @all.flat_map { |site| [site["callee"], *site["candidates"]] }.compact.uniq
      def spliced = @spliced ||= @all.select { |site| site["dispatch"] == "direct" && !site["callee"] }.map { |site| site["name"] }.uniq

      # The lines with a call that the compiler placed.
      def placed
        @placed ||= @sites.select { |site| site["kind"] == "CallNode" }.group_by { |site| @paths[site["file"]] }
          .transform_values { |sites| sites.map { |site| site["line"] }.uniq }.tap { |lines| lines.default = [] }
      end
    end
  end
end
