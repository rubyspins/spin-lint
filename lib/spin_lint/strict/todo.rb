# frozen_string_literal: true

require "yaml"

module SpinLint
  module Strict
    # What the files that are not strict yet are allowed to have. It should only shrink.
    class Todo
      FILE = ".strict_todo.yml"
      HEADER = "# What strict mode would refuse in the files that are not strict yet. Written by spin-strict --todo: fix and remove, don't add.\n"

      attr_reader :counts

      def self.read(text = File.file?(FILE) ? File.read(FILE, encoding: "UTF-8") : nil)
        return unless text

        counts = YAML.safe_load(text, fallback: {})
        unless counts.is_a?(Hash) && counts.all? { |key, count| key.is_a?(String) && count.is_a?(Integer) && count.positive? }
          raise Error, "#{FILE} must map finding names to positive integer counts"
        end

        new(counts)
      rescue Psych::Exception => e
        raise Error, "#{FILE}: #{e.message}"
      end

      def self.of(findings) = new(findings.map(&:key).tally.sort.to_h)

      def initialize(counts) = @counts = counts

      def write = File.write(FILE, HEADER + YAML.dump(@counts).delete_prefix("---\n"))

      # The same list after files were renamed: { old => new }. A key is "rule file place name".
      def renamed(files)
        moved = @counts.transform_keys do |key|
          rule, rest = key.split(" ", 2)
          old = files.keys.find { |file| rest.start_with?("#{file} ") }
          old ? "#{rule} #{files[old]}#{rest.delete_prefix(old)}" : key
        end
        self.class.new(moved)
      end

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
        return unless before

        added = now&.counts&.find { |key, count| count > before.counts.fetch(key, 0) }
        return if now && !added

        message = added ? "#{added.first} grew from #{before.counts.fetch(added.first, 0)} to #{added.last}" : "the file is gone"
        Finding.new("strict/todo-grew", FILE, 1, 0, nil, "", "", message,
          "Fix the new places, or allow each with a reason.", [], "error")
      end
    end
  end
end
