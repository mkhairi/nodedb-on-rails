# NodeDB On Rails

> ## ⚠️ ALPHA DEMO — DO NOT USE IN PRODUCTION
>
> Depends on `activerecord-nodedb-adapter` (**`0.1.0.alpha.37`**) and
> `nodedb-ruby` (**`0.1.0.alpha.24`**), both **experimental and never
> tested in production**. This app exists solely as an end-to-end smoke
> test for the adapter stack.
>
> Run on disposable data only — a daemon restart can leave the data
> directory unable to run DDL (see *Operating notes* below).

End-to-end demo proving [`activerecord-nodedb-adapter`](https://github.com/mkhairi/activerecord-nodedb-adapter) works against the
Rails 8.x request → controller → view → ActiveRecord → NodeDB stack,
over both the pgwire and native transports.

## Companion packages

| Repo | Role |
| ---- | ---- |
| [`mkhairi/nodedb-ruby`](https://github.com/mkhairi/nodedb-ruby) | core — pgwire + native connections, type map, SQL builders |
| [`mkhairi/activerecord-nodedb-adapter`](https://github.com/mkhairi/activerecord-nodedb-adapter) | Rails ActiveRecord adapter (this app's primary dependency) |
| [`mkhairi/sequel-nodedb-adapter`](https://github.com/mkhairi/sequel-nodedb-adapter) | Sequel adapter — Dataset CRUD, DDL + engine helpers |
| [`mkhairi/nodedb-on-rails`](https://github.com/mkhairi/nodedb-on-rails) | **this app** — Rails 8 sample exercising every NodeDB engine |

## What the demo covers

| Page | Engine / surface |
| ---- | ---------------- |
| `/articles` | document_strict CRUD. Use case: a knowledge base with an editorial workflow (status counts, workflow filter, column `DEFAULT`, `DESCRIBE`) |
| `/posts` | full-text search (`NodeDB::FullTextSearch`). Use case: forum search with `bm25_score()` ranking, fuzzy matching and topic facets |
| `/locations` (+ map) | Use case: route a user to the nearest edge site. Nearest-N and radius search with `ST_Distance` over `ST_Point(lon, lat)` |
| `/social_nodes` | graph — edges, traversal, PageRank (`NodeDB::Graph`). Use case: a team follow graph with `GRAPH PATH` and a `MATCH` pattern for mutual follows. The 3D graph lights the path between two people, and `?color=community` colours it by `GRAPH ALGO LOUVAIN` community. `GRAPH ALGO WCC` counts the connected components |
| `/metrics` | timeseries + `time_bucket` aggregates (`NodeDB::Timeseries`) + realtime ApexCharts system gauges (CPU load, process RSS, disk) fed by live INSERT + range-read ticks. Use case: host monitoring rollups with min / avg / max per bucket. A range switch goes from 48 hours to 4 months, and the longer ranges read the hourly aggregate |
| `/metrics/hourly` | continuous aggregate — `metrics_hourly`, an hourly rollup of `metrics` the server folds each minute (`CREATE CONTINUOUS AGGREGATE ... WITH (refresh_interval = '1m')`). Charted per host beside the raw `time_bucket` scan, with the server state from `SHOW CONTINUOUS AGGREGATES` and a Refresh button |
| `/page_views` | columnar engine. Use case: a web analytics rollup with `GROUP BY`, `COUNT` / `SUM` / `AVG`, `MIN` / `MAX` and a filtered scan. Each path opens its load time per country and device. The use case pane draws a load time histogram with p50 and p95, and views per country as bars that narrow the list |
| `/elevation_grids` | array engine (`create_array`, `ARRAY_SLICE`, `ARRAY_AGG`), reads and writes in raw SQL because the adapter has no helper for them. Use case: a terrain survey grid with window reads, per-lat and per-lon aggregates and upsert by coordinates. Each lat row opens its height profile and its cells |
| `/embeddings` | vector search (`NodeDB::Vector`). Use case: an article catalog on a schemaless collection, which does not declare the `topic` field |
| `/embeddings/graphrag` | GraphRAG: one `GRAPH RAG FUSION` statement fuses the vector seeds, a walk along their `cites` edges, and a BM25 leg on the title |
| `/embeddings/hybrid` | hybrid search (`NodeDB::HybridSearch`): `bm25_score` and `vector_distance` ranks fused with `rrf_score`. Use case: article search that reads words and meaning |
| `/sparse_docs` | sparse vector search (`NodeDB::SparseVector`): a `SPARSEVECTOR` column ranked by `sparse_score` dot product, plain AR writes. Use case: support-article search with weighted keywords from a fixed vocabulary |
| `/crdt_notes` | CRDT collection (`WITH (crdt='true')`), plain AR writes keyed by id, `crdt_state` snapshot size per note. Use case: field notes a survey crew edits, one field per write |
| `/order_feed` | change stream with three consumer groups (`CREATE CHANGE STREAM`, `SELECT * FROM STREAM`, `COMMIT OFFSET`), raw SQL because the gems have no helper for it. Use case: one order reaches a kitchen, a courier and a billing desk, and a crash redelivers events without a second receipt. A small chart per station samples its waiting events every 2 s and on each page load. Each order opens its path through the three stations |
| `/kv_sessions` | KV engine (`NodeDB::KV`). Use case: sessions with a TTL, a `KV_INCR` counter and `RATE_CHECK` rate limits. Each key opens its value, an overwrite form and Delete. The API budget shows one slot per call and a countdown to the reset. A burst of 10 calls draws allowed and refused squares. A key's pane reads it over pgwire, native, RESP and HTTP side by side, each on its own connection |
| `/audit_logs` | bitemporal collection — plain AR writes + `NodeDB::Bitemporal` time-travel reads: the versions of one entry, and the whole list as of one commit. Use case: a deploy trail that keeps its corrections, read `AS OF SYSTEM TIME`. A commit timeline shows every version of the listed entries, and a column opens the log as of that commit |
| `/valid_time` | valid-time axis — the bitemporal `rate_plans` collection with effective dates. `AS OF VALID TIME` reads the catalog in effect on a date, beside `AS OF SYSTEM TIME`. A future plan stays hidden until its date, and a read before a backdated correction shows the earlier price |
| `/stored_files` | file store — metadata in document_strict, body in kv, storage summed per content type. An upload never runs in the app: a text preview is escaped, a picture shows in an `<img>`, and a download is always an attachment |
| `/tenants` | multi-tenancy — tenant provisioning + per-connection isolation playground. Each listed tenant has a bar of its requests |
| `/rls` | row-level security — one shared `rls_notes` collection, a policy `owner = $auth.username`, a toolbar user switcher. Each demo user reads only their own rows; the App view is the superuser and sees all |
| `/typeguards` | schema graduation — a schemaless `profiles` collection with a typeguard (types, REQUIRED, CHECK, DEFAULT). Graduate runs `CONVERT COLLECTION ... TO document_strict`; Reset recreates the schemaless collection |
| `/procedures` | procedures & triggers — `CALL move_stock` checks the source bin and refuses an overdraw with `RAISE EXCEPTION`. `CALL receive_pallets` adds stock in a `FOR` loop. An `ASYNC` trigger writes a `stock_moves` audit row for each changed row. |
| `/pickups` | spatial heat map — 400 taxi pickups in a spatial collection with `GEOMETRY SPATIAL_INDEX`. Draw an area on the MapLibre map, or pick a preset, and `ST_Within` returns the pickups inside it through the R*-tree. The heat layer groups by `h3_latlngtocell`, and `geo_h3_to_boundary` gives each hexagon. Use case: fleet demand by area |
| `/topics` | topics & cron — order events on a durable topic. `PUBLISH TO` appends a message, and two consumer groups read it with `SELECT * FROM TOPIC ... CONSUMER GROUP`. Each group commits its own offset with `COMMIT OFFSET`, so a message billing has handled still waits for audit. A `CREATE SCHEDULE ... CRON` job writes a heartbeat row each minute |
| `/server_info` | connection, adapter, migrations, collections with a bar of rows each, ops `SHOW` commands. On request, the newest 10 entries of the hash-chained audit log: the server recomputes each entry's hash with `VERIFY_AUDIT_CHAIN(n, n)`, and the page compares it with the next entry's `prev_hash` |
| `/source/:demo` | the migration, models and controller of a demo page, read from disk. The Code button of each demo opens the same files in a dialog |

Each engine page opens with a use-case panel. It states the scenario, the
NodeDB features the page uses, and the SQL or ActiveRecord call behind each
widget.

Articles, Posts, Locations, Social graph, Vector search, Timeseries, Columnar,
Array, KV Store, Order feed, CRDT notes, File store,
Audit log, Valid time, Tenants and Row-level security are split pages: the list stays beside the open item, and
the divider between them moves. The last line of the list and of an open item
shows the SQL that painted it. A list loads 50 rows at a time: `paginate` in
`ApplicationController` cuts the page with Pagy, and a lazy Turbo frame asks for the
next one when it scrolls into view. Below 1024 px a split page shows one pane at a
time. A new split page needs `layout "split"` in its controller, and a
`_toolbar` and a `_list` partial. A list with pages also needs a `_rows` partial
that ends with `shared/more`.

The list of the Social graph also opens the 3D graph and the recommendations in
the right pane. The list of Locations opens the radius map there. Vector search
does the same for hybrid search. Sparse search is a split page of its own,
because it has its own docs.

Server info uses the full width under the same top bar. A view that fills
`content_for :toolbar` gets both. Home and Docs keep a readable width.

## Stack

| Layer    | Version |
| -------- | ------- |
| Ruby     | 4.0.10 (mise-managed) |
| Rails    | 8.1.4.1 |
| Puma     | 8.2.0 |
| Adapter  | `activerecord-nodedb-adapter` 0.1.0.alpha.37 |
| Core lib | `nodedb-ruby` 0.1.0.alpha.24 |
| NodeDB   | **0.7.2, upstream `main` at `6dc90172e` or newer** — local source build (`../nodedb`), pgwire `127.0.0.1:6432`, native `:6433` |
| UI       | Basecoat 1.4.6, Tailwind CSS 4.3.5 (`tailwindcss-rails`), Tabler Icons 3.59.0, highlight.js 11.13.0, Turbo 8.0.23 and Stimulus (`importmap-rails`). Propshaft serves all of them from the app, with no CDN |

## Layout

```
nodedb-on-rails/
├── Gemfile                        # rails ~> 8.1, propshaft, puma; Gemfile.local for path gems + own lockfile
├── config/
│   ├── routes.rb                  # one resource per engine demo (see table above)
│   └── database.yml               # adapter: nodedb; transport/port/db via NODEDB_* env
├── app/
│   ├── controllers/               # articles, posts, locations, social_nodes, metrics, page_views,
│   │                              # elevation_grids, embeddings, sparse_docs, crdt_notes, order_feeds, kv_sessions, audit_logs, tenants, server_info
│   ├── models/                    # one model per engine + Tenant/TenantSession pair
│   └── views/                     # Tabler-based pages, one folder per demo
├── db/migrate/                    # 001-025 with gaps — engine-aware create_* helpers, one file per demo
├── scripts/feature_smoke.rb       # 99-check end-to-end engine smoke (both transports)
└── lib/tasks/test_both_transports.rake
```

## Setup

NodeDB **0.7.2, upstream `main` at `6dc90172e` or newer**, must be
running. Until NodeDB 1.0, this app supports only the latest NodeDB
build. NodeDB can change its on-disk format between builds, so start
with a fresh data directory.
The adapter pulls the auto-generated superuser password from
`~/.local/share/nodedb/.superuser_password`.

### Clone + standard setup

```bash
git clone git@github.com:mkhairi/nodedb-on-rails.git
cd nodedb-on-rails

# Bundle pulls the NodeDB gems from GitHub (alpha; not on rubygems yet).
bundle install

# Bootstrap: creates schema_migrations + ar_internal_metadata,
# runs all migrations, records each version, dumps db/schema.rb.
# Idempotent — safe to re-run.
bundle exec ruby bin/setup

# (Optional) seed sample data across every engine
bundle exec ruby bin/rails runner db/seeds.rb

# Boot. In development Puma also runs the Tailwind watcher.
bundle exec rails server -p 3737 -b 127.0.0.1
```

`bin/rails assets:clobber` also removes `app/assets/builds/tailwind.css`. Run
`bin/rails tailwindcss:build` after it, or restart the server.

Visit <http://127.0.0.1:3737/>.

### Rebuild the database

NodeDB does not drop its built-in `default` database, so `db:reset` stops
there. This sequence acts on the development database, which is `default`
unless `NODEDB_DB` names another. The test environment uses the same database.
The sequence drops every collection and array in it, with each materialized
view, change stream, schedule, trigger and row policy. It also drops every
continuous aggregate, retention policy, procedure, alert, topic and synonym
group. That includes the objects of another app. Users, types, sequences,
functions and the migration versions stay. The sequence then builds this app's
objects again. Stop at the first command that fails:

```bash
SKIP_TEST_DATABASE=1 bundle exec ruby bin/rails db:purge
bundle exec ruby bin/setup
bundle exec ruby bin/rails runner db/seeds.rb
```

- The seed is required here. It creates the trigger, the schedule, the
  procedures and the topic.
- The users `rls_alice` and `rls_bob` stay through the purge. On a new database
  the seed creates them.
- Tenants and their users stay through the purge, but `tenant_registry`, which
  holds their passwords, does not. The Tenants demo then cannot open an old
  tenant, and its name stays taken. `SHOW TENANTS` lists the names. Give each
  tenant a new password and a new row:

  ```bash
  bundle exec ruby bin/rails runner - <<'RUBY'
  %w[test_tenant].each do |name| # the names to restore
    tenant = Tenant.new(id: name, username: "t_#{name}", password: SecureRandom.alphanumeric(16), created_at: Time.current.iso8601)
    tenant.validate!
    Tenant.connection.execute("ALTER USER #{tenant.username} SET PASSWORD #{Tenant.connection.quote(tenant.password)}")
    tenant.save!
  end
  RUBY
  ```

- Do not use `db:schema:load`, `db:setup` or `db:prepare` here. The first two
  load `db/schema.rb`. `db:prepare` loads it into a new database, and builds
  nothing after `db:purge`, which keeps the migration versions.
  `db/schema.rb` leaves out the row policy on `rls_notes`, the continuous
  aggregate, the change stream, the trigger, the procedures, the schedule and
  the topic. Without the policy, `rls_bob` reads the notes of `rls_alice`.

### Transports: pgwire (default) vs native

The adapter speaks two transports. `database.yml` is env-driven and
defaults to **pgwire**:

| Env | Transport | Port | Use for |
| --- | --------- | ---- | ------- |
| _(default)_ | pgwire (libpq) | 6432 | setup, migrations, full app |
| `NODEDB_TRANSPORT=native` | NodeDB binary, no libpq | 6433 | runtime, working engines |
| `NODEDB_PGWIRE_PORT` | pgwire, beside native | 6432 | the Articles live list under native: the native client cannot receive `LIVE SELECT` pushes. Also the Tenants and Row-level security sessions under native, and the KV wire read. Off the default ports, those sessions need it: without it they open no connection, and the page shows an error |
| `NODEDB_NATIVE_PORT` | native, beside pgwire | 6433 | the KV wire read |
| `NODEDB_HTTP_PORT` | HTTP API | 6480 | the KV wire read. It creates an API key that expires in 60 s, and revokes it. With the app's daemon off the default ports, a wire leg without its env port is off |
| `NODEDB_RESP_PORT` | RESP | none: off | the KV wire read. RESP is off on a default daemon: start NodeDB with `NODEDB_PORT_RESP` |
| `RAILS_DEVELOPMENT_HOSTS` | none | none | development only: more host names the app answers, comma-separated. Rails already answers `localhost`, `*.localhost`, `*.test` and any IP address |

```bash
# Setup / migrations run over either transport (default pgwire).
bundle exec ruby bin/setup

# Run the app over the native binary protocol (no libpq):
NODEDB_TRANSPORT=native bundle exec rails server -p 3737 -b 127.0.0.1
```

The native transport matches pgwire on `38d9d9f91` (retested
2026-12-31): `feature_smoke` passes 99/99 and the minitest suite has no
failure on both legs (`rails test`, see *Test results*). pgwire remains the
documented primary transport — the hand-rolled native client will be
replaced by NodeDB's official SDK once one ships. `/server_info` shows
the active transport.

### Operating notes (current upstream)

- **A daemon restart can wedge the data directory's DDL.** Stored rows
  survive and reads/writes keep working, but metadata-log replay can
  stick on a descriptor anomaly, after which every `CREATE` / `DROP`
  fails with `metadata propose timed out`. Recovery is a fresh data
  dir plus `bin/setup` + seeds, so keep this demo on disposable data.
- Dev and test environments share the bootstrapped database, named
  `default`.
- Rapid one-off connections can hit transient
  `Password authentication failed` rejections with correct
  credentials — retry after ~1s; pooled Rails connections are
  unaffected.

[ar-bugs]: https://github.com/mkhairi/activerecord-nodedb-adapter/issues?q=%22%5Bupstream%3ANodeDB%5D%22

### Monorepo development setup

If you have the sister gem repos checked out alongside this one and want
`bundle install` to pick up your local edits without a `git push` round
trip, drop a `Gemfile.local` (gitignored) at the project root:

```ruby
# Gemfile.local
lockfile File.expand_path("Gemfile.local.lock", __dir__)
gem "nodedb-ruby",                 path: "../path/to/nodedb-ruby"
gem "activerecord-nodedb-adapter", path: "../path/to/activerecord-nodedb-adapter"
```

The main `Gemfile` evaluates this file when present and falls back to the
GitHub `git:` sources otherwise. Either way the adapter works the same.

`Gemfile.lock` pins the released gem commits. The `lockfile` line (Bundler 4)
keeps your local paths in a second, gitignored lockfile. Without it, Bundler
writes them into `Gemfile.lock`.

## CRUD walkthrough (verified via curl)

```bash
# A write needs the forgery token of a page, and the session cookie it came with.
JAR=$(mktemp)
TOKEN=$(curl -sS -c "$JAR" http://127.0.0.1:3737/articles/new \
  | grep -oE 'name="csrf-token" content="[^"]+"' | sed -E 's/.*content="([^"]+)"/\1/')

# CREATE
LOC=$(curl -sS -i -b "$JAR" -X POST http://127.0.0.1:3737/articles \
  --data-urlencode "authenticity_token=$TOKEN" \
  -d "article[title]=NodeDB+rocks&article[body]=Rails+8.1+%2B+pgwire" \
  | awk -F': ' '/^location/ {print $2}' | tr -d '\r\n')

# READ
curl -sS "$LOC"

# UPDATE  (Rails uses _method to spoof PATCH on form-encoded POST)
ID=$(echo "$LOC" | grep -oE '[a-f0-9-]{36}')
curl -sS -b "$JAR" -X POST "http://127.0.0.1:3737/articles/$ID" \
  --data-urlencode "authenticity_token=$TOKEN" \
  -d "_method=patch&article[title]=Edited"

# DELETE
curl -sS -b "$JAR" -X POST "http://127.0.0.1:3737/articles/$ID" \
  --data-urlencode "authenticity_token=$TOKEN" -d "_method=delete"

# LIST
curl -sS http://127.0.0.1:3737/articles
```

All seven REST routes (index, show, new, create, edit, update, destroy) plus
`/articles/search?q=…` (the same list as `/articles?q=…`) return the expected
status codes and rendered HTML.

## NodeDB-specific adjustments

These are what the sample app does differently from a typical Postgres-backed
Rails app — and why.

### 1. `document_strict` engine instead of schemaless

A bare `create_collection :articles` creates a schemaless document
collection. NodeDB stores and returns every field, but it reports only `id`
as a column. `Article.create!(title: ...)` then raises
`ActiveModel::UnknownAttributeError` until the model declares the attribute.
A `document_strict` collection declares its columns, so the model needs no
`attribute` lines.

Use the per-engine helper from `activerecord-nodedb-adapter`:

```ruby
class CreateArticles < ActiveRecord::Migration[8.0]
  def up
    create_document_strict :articles do |t|
      t.column :id,    "TEXT PRIMARY KEY"
      t.column :title, :text
      t.column :body,  :text
    end
  end
end
```

The same shape works for all engines: `create_timeseries`,
`create_kv`, `create_columnar`, `create_spatial`,
`create_document_strict`. Pass `engine_options:` for engine-specific
WITH-clause settings (retention, compression, etc).

### 2. Models are plain ActiveRecord

ActiveRecord qualifies every hash-condition (`"articles"."title" = ...`).
NodeDB evaluates the qualified SQL as sent, so **models need no
workaround**:

```ruby
class Article < ApplicationRecord
  self.table_name  = "articles"
  self.primary_key = "id"

  validates :title, presence: true

  before_create { self.id ||= SecureRandom.uuid }
end
```

`where(title: ...)`, conditional counts, grouped calculations, and
AR's default `SELECT "articles".*` projection all behave normally.
NodeDB has `SERIAL` keys and sequences. Text UUID PKs via `before_create`
stay the house pattern. On `columnar`, `kv`, `spatial`, `timeseries` and
`vector`, a `create` without an id raises, so the model must set the id there.

### 3. Schema migrations work via the adapter

Rails normally tracks every applied migration's version in a
`schema_migrations` table; in **development** AR's `check_pending!` hook
runs on every request and raises `PendingMigrationError` if any
migration in `db/migrate/` isn't recorded. The stock `postgresql` adapter
cannot create that table on NodeDB. NodeDB accepts `CREATE TABLE`, but it
rejects the `max_identifier_length` setting that Rails reads first.

The adapter ships **NodeDB-aware** `SchemaMigration` and
`InternalMetadata` subclasses that use
`CREATE COLLECTION ... WITH (engine='document_strict')` plus
NodeDB-safe read/write shapes. Effect:

- `config/environments/development.rb` keeps the Rails default
  `migration_error: :page_load` — no override needed.
- `bin/setup` (provided here) creates both tracking collections, runs
  every migration, and records the versions. Idempotent.
- `rails db:migrate` / `db:rollback` work end-to-end, including the
  schema dump.

```bash
mise x -- bundle exec ruby bin/setup
# ==> Creating schema_migrations + ar_internal_metadata
# ==> 001_create_articles.rb — migrate(:up)
# ...
# Done.
#   versions:           ["001", "002", ...]
```

After running `bin/setup`, every page in dev serves normally and
`schema_migrations` lives as a real NodeDB collection (`SHOW
COLLECTIONS` lists it). To inspect manually:

```ruby
ActiveRecord::Base.connection_pool.schema_migration.versions
# => ["001", "002", ...]

ActiveRecord::Base.connection_pool.internal_metadata[:environment]
# => "development"
```

### 4. `database.yml` reads NodeDB's auto-generated password

```yaml
default: &default
  adapter:  nodedb
  host:     localhost
  port:     6432
  database: default
  username: nodedb
  password: <%= ENV.fetch("NODEDB_PASSWORD") {
    File.read(File.expand_path("~/.local/share/nodedb/.superuser_password")).strip rescue ""
  } %>
```

## Known issues

NodeDB-side quirks the stack works around (and the ones it can't) are
tracked centrally, not here: the user-facing rollup is the adapter's
[`docs/KNOWN_ISSUES.md`](https://github.com/mkhairi/activerecord-nodedb-adapter/blob/main/docs/KNOWN_ISSUES.md),
backed by its [issue tracker][ar-bugs]. The ones that shape day-to-day
use of this demo are summarised under *Operating notes* above.

## Test results

`bin/ci` runs the full gate: rubocop, bundler-audit, importmap audit,
brakeman, `rake test:both_transports`, the system tests over pgwire, and
`feature_smoke` over both transports. The system tests drive Google Chrome
headless, so Chrome must be installed. GitHub CI runs the scans and lint
only, because the tests need a NodeDB server. Leave `NODEDB_PORT` unset:
when it is set, both transports use that one port. With a `Gemfile.local` present, `bin/ci` tests
`Gemfile.local.lock`.

Verified against upstream `main`, both transports. `feature_smoke`,
`rails test`, the system tests and the adapter suite were run on `38d9d9f91`
(2026-12-31), the CRUD walkthrough on 2026-07-05:

- `scripts/feature_smoke.rb` — **99/99** over pgwire, **99/99** over native
  (every engine end-to-end, including the tenants isolation proof)
- `rails test` — **459 runs, 0 failures, 0 skips** on both transports
- `rails test:system` — **70 runs, 0 failures, 0 skips** over pgwire, headless
  Chrome 158
- Adapter RSpec suite — **1274 examples, 0 failures**
- CRUD walkthrough — all 7 REST verbs pass against a live NodeDB build
