# frozen_string_literal: true

module SpinLint
  module Strict
    # The branch that a change goes to. Strict mode must not get weaker against it unnoticed.
    class Base
      def initialize(ref) = @ref = commit(ref)

      # The base branch when GitHub Actions checks a pull request, else nil. A shallow clone doesn't have it.
      def self.of_pull_request
        branch = ENV["GITHUB_BASE_REF"].to_s
        return if branch.empty?

        ref = "refs/remotes/origin/#{branch}"
        return ref if system("git", "rev-parse", "--verify", "--quiet", ref, out: File::NULL)

        shallow = Open3.capture2("git", "rev-parse", "--is-shallow-repository").first.strip == "true"
        fetched = system("git", "fetch", "--quiet", *("--depth=1" if shallow), "origin", "+refs/heads/#{branch}:#{ref}")
        fetched ? ref : raise(Error, "can't fetch #{branch} to compare with")
      end

      # Files that were strict there and are not now. A deleted file is no loss, and a renamed one is followed.
      def lost
        strict_before.filter_map do |file|
          now = renames.fetch(file, file)
          next unless File.file?(now)

          source = Source.new(now)
          finding(now, source) unless source.strict?
        end
      end

      def read(file)
        text, status = git("show", "#{@ref}:./#{file}")
        status.success? ? text : nil
      end

      def todo = Todo.read(read(Todo::FILE))&.renamed(renames)

      private

      # Where the branch left the base, so that what the base gained since is not held against it. A shallow clone doesn't know.
      def commit(ref)
        found, status = git("rev-parse", "--verify", "--quiet", "#{ref}^{commit}")
        raise Error, "there is no #{ref} to compare with. Fetch it, or leave --base out." unless status.success?

        fork, status = git("merge-base", found.strip, "HEAD")
        status.success? ? fork.strip : found.strip
      end

      def strict_before
        files, status = git("grep", "-zl", "strict:", @ref, "--", "*.rb")
        raise Error, "could not check strict directives in #{@ref}" unless [0, 1].include?(status.exitstatus)

        files.split("\0").map { |line| line.delete_prefix("#{@ref}:") }.select { |file| Source.new(file, read(file)).strict? }
      end

      def renames
        @renames ||= git("diff", "--relative", "-M", "--diff-filter=R", "--name-status", "-z", @ref).first.split("\0")
          .each_slice(3).to_h { |_, old, current| [old, current] }
      end

      def finding(file, source)
        line = source.switches.first&.first || 1
        Finding.new("strict/removed", file, line, 0, nil, "", "", "this file was strict and no longer is",
          "Put `# strict: true` back, or write `# strict: false` with `# strict: allow REASON` below it.", [],
          source.off_with_reason? ? "allowed" : "error")
      end

      def git(*args)
        out, _, status = Open3.capture3("git", *args)
        [out.force_encoding("UTF-8"), status]
      end
    end
  end
end
