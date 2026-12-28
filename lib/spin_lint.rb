# frozen_string_literal: true

require_relative "spin_lint/version"
require_relative "spin_lint/project"
require_relative "spin_lint/frozen_literals"
require_relative "spin_lint/reek_config"
require_relative "spin_lint/tools"
require_relative "spin_lint/cli"

module SpinLint
  CONFIG = File.expand_path("../config", __dir__)
end
