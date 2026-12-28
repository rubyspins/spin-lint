# frozen_string_literal: true

require "json"
require "tempfile"
require "yaml"

module SpinLint
  # reek can't inherit a config, so the shared rules, the project's .reek.yml and its todo are merged into one file.
  class ReekConfig
    OWN = ".reek.yml"
    TODO = ".reek_todo.yml"
    HEADER = "# What reek found when spin-lint was added. Written by spin-lint --todo: fix and remove, don't add.\n"

    def initialize(own = [OWN, TODO]) = @sources = [File.join(CONFIG, "reek.yml"), *own]

    def with_file
      Tempfile.create(["reek", ".yml"]) do |file|
        file.write(YAML.dump(to_h))
        file.close
        yield file.path
      end
    end

    def to_h = @sources.select { |path| File.file?(path) }.map { |path| YAML.load_file(path) || {} }.reduce { |all, own| merge(all, own) }

    # smells: what `reek --format json` prints.
    def self.write_todo(smells)
      return File.delete(TODO) if smells.empty? && File.file?(TODO)
      return if smells.empty?

      excludes = smells.group_by { |smell| smell["smell_type"] }.sort.to_h do |type, found|
        [type, { "exclude" => found.map { |smell| smell["context"] }.uniq.sort }]
      end
      File.write(TODO, HEADER + YAML.dump("detectors" => excludes).delete_prefix("---\n"))
    end

    private

    def merge(all, own)
      all.merge(own) do |_key, left, right|
        next merge(left, right) if left.is_a?(Hash) && right.is_a?(Hash)

        left.is_a?(Array) && right.is_a?(Array) ? left | right : right
      end
    end
  end
end
