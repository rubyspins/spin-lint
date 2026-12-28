# spin-lint

The lint rules of [Ruby Spins](https://rubyspins.org) projects, and one command to check them. It is a development tool for CRuby; the code it checks may run on Spinel too.

## Use

```ruby
# Gemfile
group :lint do
  gem "spin-lint", "~> 0.1", require: false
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
