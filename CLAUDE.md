# nodedb-on-rails — project rules

Workspace-wide rules (branch/PR workflow, upstream-bug lifecycle,
versioning, "what to never do") live in the monorepo root:
`../CLAUDE.md`. **Read that first.** Anything below adds or overrides
for this app only.

## Project

End-to-end Rails 8 demo for `activerecord-nodedb-adapter` and the
NodeDB ecosystem. Exercises every NodeDB engine through a real
controller → view → ActiveRecord stack (pgwire by default; switch with
`NODEDB_TRANSPORT=native`): documents (Article, Post), graph
(SocialNode), spatial-via-document_strict (Location), KV (KvSession),
timeseries (Metric), full-text search, vector (Embedding), and a
bitemporal audit log (AuditLog).

Status: **alpha demo** (`0.1.0.alpha.1`). Disposable data only.

## Setup + tests

```bash
bundle install                                          # gems via github:
bundle exec ruby bin/setup                              # bootstrap migrations + dump db/schema.rb
bundle exec ruby bin/rails runner db/seeds.rb           # seed across every engine
bundle exec ruby bin/rails runner scripts/feature_smoke.rb   # 73-check engine smoke
bundle exec rails server -p 3737 -b 127.0.0.1           # browse http://127.0.0.1:3737/
```

Puma runs the Tailwind watcher in development, and `test:prepare` builds the
CSS for tests. `bin/rails assets:clobber` also removes
`app/assets/builds/tailwind.css`: run `bin/rails tailwindcss:build` after it.

Full test pass (run before any PR merges — pgwire AND native must be
green):

```bash
bin/ci    # rubocop, bundler-audit, importmap audit, brakeman, then
          # test:both_transports, test:system (pgwire, headless Chrome)
          # and feature_smoke over pg + native
```

GitHub CI runs the scans and lint only: no public NodeDB image exists.
Leave `NODEDB_PORT` unset: when it is set, both transports use that one port.
With a `Gemfile.local` present, `bin/ci` tests `Gemfile.local.lock`. Move
`Gemfile.local` aside and run `bundle install` to test the committed
`Gemfile.lock`.

Note: dev and test environments share the bootstrapped database, named
`default`, by convention (CREATE DATABASE'd databases were unusable for most of
the alpha, since fixed upstream).

Drop a `Gemfile.local` (gitignored) for monorepo dev against local gem
checkouts; the main `Gemfile` evaluates it when present. Give it the
`lockfile` line from the README, so `Gemfile.lock` stays unchanged.

## License

BSD 2-Clause. See `LICENSE.md`.
