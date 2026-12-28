# Changelog

## [0.2.0] - 2026-12-28

- `# frozen_string_literal: true` is required only in the Ruby files a gem ships. `spin-lint -a` adds it there and removes it from the gem's other files. `Style/FrozenStringLiteralComment` is off.

## [0.1.0] - 2026-12-28

- Shared RuboCop, reek and clint rules.
- `spin-lint` runs RuboCop, reek, flay, debride, shellcheck, actionlint and herb where they apply.
