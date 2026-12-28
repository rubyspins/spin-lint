# frozen_string_literal: true

require "open3"
require "rbconfig"

module SpinLint
  # Runs the linters: Ruby ones from this bundle, the others from PATH.
  module Tools
    extend self

    def run(name, *args) = system(*command(name), *args)

    def capture(name, *args)
      out, err, status = Open3.capture3(*command(name), *args)
      raise Error, "#{name} failed:\n#{err}#{out}" if status.exitstatus.nil? || status.exitstatus > 2 || (out.empty? && !status.success?)

      out
    end

    def installed?(name) = ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? { |dir| File.executable?(File.join(dir, name)) }

    private

    def command(name) = [RbConfig.ruby, Gem.bin_path(name, name)]
  end

  class Error < StandardError; end
end
