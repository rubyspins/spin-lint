# Changelog

## Unreleased

- A file with `# frozen_string_literal: true` now fails, in apps as well as gems. It was a hint, for gems only. Run Ruby with `--enable-frozen-string-literal`; `spin-lint -a` removes the comments. `examples/` and `templates/` are still left alone.
- `spin-strict` reads two new notes of the compiler, when Spinel gives them: which type a signature declared, and which methods were not compiled. An unused method that yields no longer passes for a checked one.
- `spin-lint -a` works on files with non-ASCII text when no locale is set.
- `spin-strict` asks for signatures of aliases and of the readers of a `Struct` or `Data`, knows `module_function`, and puts `class ::Name` at the top level.
- Needs Ruby 3.4 or later. Ruby 3.2 has reached the end of its life, and 3.3 does in March 2027.

## [0.3.1] - 2026-12-31

- No file needs `# frozen_string_literal: true`: run Ruby with `--enable-frozen-string-literal`. `spin-lint -a` removes the comment from all of a gem's files.

## [0.3.0] - 2026-12-29

- `spin-strict` checks the files that say `# strict: true`: no value or call may fall back to dynamic execution unless `sig/` declares it, Spinel has no other form for it, or a comment gives the reason.
- `spin-strict --base` refuses a file that stopped being strict and a todo list that grew. `--todo`, `--report` and `--suggest` help a project get there.
- `Layout/EmptyLineAfterMagicComment` is off: it would separate `# strict: true` from the comment above it.

## [0.2.0] - 2026-12-28

- `# frozen_string_literal: true` is required only in the Ruby files a gem ships. `spin-lint -a` adds it there and removes it from the gem's other files. `Style/FrozenStringLiteralComment` is off.

## [0.1.0] - 2026-12-28

- Shared RuboCop, reek and clint rules.
- `spin-lint` runs RuboCop, reek, flay, debride, shellcheck, actionlint and herb where they apply.
