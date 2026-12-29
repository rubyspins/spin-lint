# frozen_string_literal: true

require "json"
require "tmpdir"

module SpinLint
  module Strict
    # What the compiler inferred for one program, from `spinel --emit-types`.
    class Compiler
      AT_ONCE = 2

      def initialize(signatures, options)
        @command = [ENV.fetch("SPINEL", "spinel")]
        # A signature that the code contradicts would make the whole check worthless.
        trusted = signatures.any? ? ["--strict-rbs"] : []
        @options = [*signatures.flat_map { |dir| ["--rbs", dir] }, *trusted, *options]
      end

      # One answer per entry, in their order.
      def run(entries)
        Dir.mktmpdir do |dir|
          jobs = Queue.new
          entries.each_with_index { |entry, index| jobs << [entry, index] }
          jobs.close
          answers = []
          Array.new(AT_ONCE) { Thread.new { work(jobs, answers, dir) } }.each(&:value)
          answers
        end
      end

      private

      def work(jobs, answers, dir)
        Thread.current.report_on_exception = false
        while (job = jobs.pop)
          entry, index = job
          answers[index] = compile(entry, File.join(dir, "#{index}.json"))
        end
      end

      def compile(entry, out)
        said, status = Open3.capture2e(*@command, *@options, entry, "--emit-types", "-o", out)
        raise Error, "the compiler refused #{entry}:\n#{said}" unless status.success? && File.file?(out)

        JSON.parse(File.read(out, encoding: "UTF-8"))
      rescue Errno::ENOENT
        raise Error, "#{@command.first} is not installed. SPINEL names another one."
      end
    end
  end
end
