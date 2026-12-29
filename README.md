# spin-lint

The lint rules of [Ruby Spins](https://rubyspins.org) projects, and one command to check them. It is a development tool for CRuby; the code it checks may run on Spinel too.

## Use

```ruby
# Gemfile
group :lint do
  gem "spin-lint", "~> 0.2", require: false
end
```

```yaml
# .rubocop.yml
inherit_gem:
  spin-lint: config/rubocop.yml
inherit_mode:
  merge: [Exclude]
```

RuboCop reads the Ruby version from the gemspec or `.ruby-version`. A project with neither sets `AllCops: TargetRubyVersion`.

```sh
bundle exec spin-lint          # check
bundle exec spin-lint -a       # let RuboCop fix what it safely can, then check
bundle exec spin-lint --todo   # accept what is left for now
```

| Linter | Checks | Needs |
| --- | --- | --- |
| RuboCop, reek | Ruby | nothing |
| frozen literals | `# frozen_string_literal: true` in every Ruby file a gem ships | a gemspec |
| flay, debride | duplication and unused methods; hints only | nothing |
| shellcheck | shell scripts | `shellcheck` |
| actionlint | `.github/workflows` | `actionlint` |
| herb | `.erb` and `.html.erb` templates | `npx` |
| clint | that each `clint.config.json` has the [shared rules](config/clint.config.json) | nothing |

A linter with nothing to check doesn't run. One that isn't installed is skipped, but fails when `CI` is set. What `AllCops: Exclude` in `.rubocop.yml` lists is skipped by all of them.

A project's own reek rules go in `.reek.yml`, on top of the shared ones. Its own `.herb.yml` replaces the [shared one](config/herb/.herb.yml). `--todo` writes `.rubocop_todo.yml` and `.reek_todo.yml`; they should only shrink.

## Strict mode

```ruby
# frozen_string_literal: true
# strict: true
```

Use a single `# strict: true` or `# strict: false` header. A strict file promises that every fallback to dynamic execution is deliberate, unavoidable or reported. It is ordinary Ruby: CRuby ignores the comment, and nothing about the program changes. `spin-strict` checks the promise with [Spinel](https://github.com/matz/spinel), which must be on `PATH` or named by `SPINEL`:

```sh
bundle exec spin-strict test/sample_test.rb                      # a program that loads the files in lib/
bundle exec spin-strict --base origin/main test/sample_test.rb   # and refuse a file that stopped being strict
bundle exec spin-strict --suggest test/sample_test.rb            # files that could be strict today
bundle exec spin-strict --report test/sample_test.rb             # counts; refuses nothing
bundle exec spin-strict --todo test/sample_test.rb               # accept what the other files have now
```

| In a strict file | |
| --- | --- |
| A parameter or return that takes any type, and `sig/` doesn't say so | refused |
| A call looked up at run time | refused |
| A public method without a signature in `sig/` | refused |
| A file that none of the programs loads | refused |
| `untyped`, a union, or a list with nils in `sig/` | accepted, counted |
| `is_a?`, `kind_of?`, `instance_of?` or `nil?` on a value declared so | accepted, counted |
| A list or hash of objects, which Spinel can't unbox | accepted, counted |
| `# strict: allow REASON` on the line or the one above | accepted, counted |

A value is followed from `sig/` through parameters, instance variables, block parameters and variables set once, within one method. What can't be followed counts as an accident.

- **Files that aren't strict yet:** `--todo` writes `.strict_todo.yml`. From then on nothing may be added to them, and `--base` checks each finding separately. Removing an entry does not permit adding another; a renamed file keeps its entries.
- **Pull requests:** on GitHub Actions `--base` is the pull request's base branch unless you name another.
- **Leaving strict mode:** write `# strict: false`, with `# strict: allow REASON` on the next line. Without it `--base` refuses.
- **Only a project's own check counts.** Spinel infers types from the whole program, so an app may still use a strict gem in a way that makes it dynamic.
- **Name programs that use the code.** The compiler says nothing about a method that no entry calls. `spin-strict` counts those, and `--report` lists them.

Exit status: 0 when nothing is refused, 1 when something is, 2 when the check could not run.

## Style

```ruby
module Users
  extend self # or def self.find; not module_function

  def find(id) = DB.first({ id:, active: true })

  def name(user)
    return "Guest" if user.nil?

    user[:name]
  end
end
```

String literals are frozen, as Spinel compiles them. Only the files in the gemspec need the comment for it. Tests, scripts and apps run Ruby with `--enable-frozen-string-literal` instead, and `spin-lint -a` removes the comment from a gem's other files. `examples/` and `templates/` are left alone.

Double quotes, 150 columns, no trailing commas, parentheses as you like. Methods have up to 15 lines. The rest is in [config/rubocop.yml](config/rubocop.yml).

## License

MIT
