# frozen_string_literal: true

require "yaml"

module SpinLint
  module Strict
    # What the files that are not strict yet are allowed to have. It should only shrink.
    class Todo
      FILE = ".strict_todo.yml"
      HEADER = "# What strict mode would refuse in the files that are not strict yet. Written by spin-strict --todo: fix and remove, don't add.\n"

      attr_reader :counts

      def self.read(text = File.file?(FILE) ? File.read(FILE, encoding: "UTF-8") : nil) = text && new(YAML.safe_load(text) || {})
      def self.of(findings) = new(findings.map(&:key).tally.sort.to_h)

      def initialize(counts) = @counts = counts

      def size = @counts.values.sum
      def write = File.write(FILE, HEADER + YAML.dump(@counts).delete_prefix("---\n"))

      # As many of a kind in a method as there were are fine. One more is new.
      def fresh(findings)
        left = @counts.dup
        findings.reject { |finding| left.fetch(finding.key, 0).positive? && (left[finding.key] -= 1) }
      end

      # Entries nobody needs any more.
      def spent(findings)
        now = findings.map(&:key).tally
        @counts.sum { |key, count| [count - now.fetch(key, 0), 0].max }
      end

      # before: the todo of the base branch.
      def self.growth(before, now)
        return unless before && (now.nil? || now.size > before.size)

        Finding.new("strict/todo-grew", FILE, 1, 0, nil, "", "", now ? "#{before.size} places became #{now.size}" : "the file is gone",
          "Fix the new places, or allow each with a reason.", [], "error")
      end
    end
  end
end
