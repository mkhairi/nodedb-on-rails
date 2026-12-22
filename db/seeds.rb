# Seed data for the NodeDB On Rails sample app.
# Run: bin/rails runner db/seeds.rb
#
# The fixtures describe one imaginary product — a developer platform
# with a knowledge base, a community forum, edge sites, a team graph,
# host telemetry, page-view analytics, a semantic-search catalog, session
# state, uploaded reports, an audit trail, effective-dated rate plans,
# RLS notes, guarded profiles, warehouse stock, taxi pickups and a durable
# topic — so each engine holds data belonging to the same story rather
# than an isolated toy row.
#
# Idempotent: every section clears its own prior fixtures before
# inserting. Safe to re-run.

require "securerandom"

conn = ActiveRecord::Base.connection

# NodeDB rejects a multi-key predicate DELETE ("OLLP dependent-read
# exhausted 5 retries ... consider rephrasing as a static-key UPDATE"),
# so clear one primary key at a time. Clearing the whole collection
# rather than just this file's ids keeps a re-seed from stacking new
# fixtures on top of an older generation's.
# The audit trail seeds once and then skips, because each delete leaves a
# tombstone version in its history. Start from a fresh data directory to
# re-seed it.
def already_seeded?(conn, collection, predicate = nil)
  sql = "SELECT id FROM #{collection}"
  sql += " WHERE #{predicate}" if predicate
  conn.execute(sql).to_a.any?
rescue StandardError
  false
end

def clear_collection(model)
  model.pluck(:id).each { |id| model.where(id: id).delete_all }
end

puts "==> articles (document_strict) — knowledge base with an editorial workflow"
# id, status, section, title, body
KB = [
  [ "kb_quickstart", "published", "getting-started",
   "Quickstart: your first deployment",
   "Install the CLI, authenticate with a project token, and run `platform deploy`. " \
   "The first deploy provisions a project, a production environment and a default domain." ],
  [ "kb_environments", "published", "deploy",
   "Environments and promotion",
   "Every project gets production and preview environments. Preview environments are " \
   "created per pull request and torn down when the branch merges. Promotion copies the " \
   "build artifact rather than rebuilding, so what you tested is what ships." ],
  [ "kb_secrets", "published", "security",
   "Managing secrets",
   "Secrets are encrypted at rest and injected as environment variables at boot. " \
   "Rotating a secret triggers a rolling restart; the old value stays readable to " \
   "running instances until they cycle." ],
  [ "kb_regions", "published", "deploy",
   "Choosing a region",
   "Pick the region closest to your database, not your users — the round trip that " \
   "matters is app-to-database. Static assets are served from every edge site regardless." ],
  [ "kb_scaling", "review", "operations",
   "Autoscaling rules",
   "Instances scale on request concurrency, not CPU. The default target is 40 concurrent " \
   "requests per instance. Background workers scale on queue depth instead." ],
  [ "kb_databases", "published", "data",
   "Connecting a database",
   "Connection strings live in the environment. Use a pooler for serverless workloads: " \
   "each instance holds a small pool, and instance count changes faster than a database " \
   "can accept new backends." ],
  [ "kb_logging", "published", "operations",
   "Structured logging",
   "Anything written to stdout is captured. Emit JSON objects with a `level` key and the " \
   "log viewer will index the fields for filtering." ],
  [ "kb_metrics", "review", "operations",
   "Metrics and alerts",
   "Host and application gauges are retained for 30 days at full resolution. Alerts " \
   "evaluate on a five-minute window to avoid paging on a single slow request." ],
  [ "kb_rollbacks", "published", "deploy",
   "Rolling back a bad deploy",
   "Every deploy keeps its artifact. `platform rollback` repoints traffic at the previous " \
   "build without a rebuild, so recovery time is a health check, not a CI run." ],
  [ "kb_migrations", "draft", "data",
   "Running database migrations",
   "Run migrations as a release command, before traffic shifts. Keep them backward " \
   "compatible for one deploy so a rollback does not land on a schema it cannot read." ],
  [ "kb_webhooks", "draft", "integrations",
   "Webhooks and retries",
   "Webhook deliveries retry with exponential backoff for 24 hours. Respond 2xx quickly " \
   "and do the work asynchronously — the delivery timeout is 10 seconds." ],
  [ "kb_limits", "published", "getting-started",
   "Platform limits",
   "Request bodies cap at 100 MB, response streaming has no cap, and a single build may " \
   "run for 45 minutes. Background jobs have no wall-clock limit." ]
].freeze

clear_collection(Article)
KB.each do |id, status, section, title, body|
  Article.create!(id: id, status: status, section: section, title: title, body: body)
end

puts "==> posts (FTS) — community forum"
# id, topic, title, body
FORUM = [
  [ "post_vector_search", "search",
   "Vector search on a budget",
   "We replaced a managed vector service with an approximate nearest neighbour index " \
   "next to our primary data. Recall stayed above 95% and the cosine similarity numbers " \
   "matched within noise. The win was operational: one system to back up, not two." ],
  [ "post_hotwire", "frontend",
   "Hotwire in production, one year on",
   "Turbo Drive and Stimulus carried the whole application. No build step, no hydration " \
   "bugs, and the JavaScript bundle never grew past 40 KB. Turbo Streams over WebSocket " \
   "handle the live pages." ],
  [ "post_pg_tuning", "databases",
   "Postgres tuning that actually mattered",
   "shared_buffers and work_mem got all the attention, but the fix was a missing index " \
   "on a foreign key and a connection pooler. Measure before turning knobs." ],
  [ "post_k8s_regret", "operations",
   "We moved off Kubernetes",
   "Three engineers cannot run a control plane and a product. Boring virtual machines " \
   "with a deploy script recovered a week per month of maintenance time." ],
  [ "post_oncall", "operations",
   "Making on-call humane",
   "Every page must be actionable. We deleted two thirds of our alerts, and mean time to " \
   "recovery went down, because the remaining pages were read instead of dismissed." ],
  [ "post_graph_model", "databases",
   "Modelling a social graph without a graph database",
   "Adjacency lists in a relational table carried us to a million edges. Traversal depth, " \
   "not edge count, is what eventually pushed us to a real graph engine." ],
  [ "post_timeseries", "databases",
   "Downsampling telemetry",
   "Raw samples at one second, five-minute rollups after a week, hourly after a month. " \
   "Storage dropped 90% and no dashboard noticed." ],
  [ "post_search_ux", "search",
   "Full-text search is a UX problem",
   "Stemming and fuzzy matching fixed the recall complaints. Ranking fixed the rest: " \
   "users read three results, so result four might as well not exist." ],
  [ "post_migrations", "databases",
   "Zero-downtime migrations, honestly",
   "Expand, backfill, contract. The backfill is the dangerous part — batch it, throttle " \
   "it, and make it resumable, because it will be interrupted." ],
  [ "post_caching", "frontend",
   "Cache invalidation, the easy half",
   "Key by content hash and the invalidation problem mostly evaporates. What remains is " \
   "deciding how stale is acceptable, which is a product question." ],
  [ "post_costs", "operations",
   "Where the cloud bill actually goes",
   "Egress and idle capacity, in that order. Compute was a third of the bill and the only " \
   "line item anyone had optimised." ],
  [ "post_rails_scale", "databases",
   "Rails at a few thousand requests per second",
   "The framework was never the bottleneck. Database round trips per request was the " \
   "number that mattered, and it fell by half after one afternoon with the query log." ]
].freeze

clear_collection(Post)
FORUM.each { |id, topic, title, body| Post.create!(id: id, topic: topic, title: title, body: body) }

puts "==> locations (document_strict + ST_Distance) — edge sites"
SITES = {
  "site_kul" => [ "Kuala Lumpur",   3.1390,  101.6869 ],
  "site_sin" => [ "Singapore",      1.3521,  103.8198 ],
  "site_hkg" => [ "Hong Kong",     22.3193,  114.1694 ],
  "site_nrt" => [ "Tokyo",         35.6762,  139.6503 ],
  "site_syd" => [ "Sydney",       -33.8688,  151.2093 ],
  "site_bom" => [ "Mumbai",        19.0760,   72.8777 ],
  "site_fra" => [ "Frankfurt",     50.1109,    8.6821 ],
  "site_lhr" => [ "London",        51.5074,   -0.1278 ],
  "site_cdg" => [ "Paris",         48.8566,    2.3522 ],
  "site_iad" => [ "Ashburn",       39.0438,  -77.4874 ],
  "site_sfo" => [ "San Francisco", 37.7749, -122.4194 ],
  "site_gru" => [ "Sao Paulo",    -23.5505,  -46.6333 ]
}.freeze

clear_collection(Location)
SITES.each { |id, (name, lat, lon)| Location.create!(id: id, name: name, lat: lat, lon: lon) }

puts "==> social_nodes + edges (graph) — team follow graph"
PEOPLE = {
  "alice" => "Alice Tan",    "bob"   => "Bob Ismail",
  "carol" => "Carol Wong",   "dave"  => "Dave Kumar",
  "erin"  => "Erin Fitzroy", "frank" => "Frank Osei",
  "grace" => "Grace Lim",    "hana"  => "Hana Sato",
  "ivan"  => "Ivan Petrov",  "julia" => "Julia Costa",
  "kenji" => "Kenji Mori",   "lena"  => "Lena Novak"
}.freeze

# Three clusters joined by a few bridge edges, so PageRank has
# structure to find and traversal depth is more than a straight line.
FOLLOWS = [
  %w[alice bob], %w[alice carol], %w[bob carol], %w[carol alice],
  %w[bob dave], %w[dave alice], %w[carol dave],
  %w[erin frank], %w[frank grace], %w[grace erin], %w[frank erin],
  %w[hana ivan], %w[ivan julia], %w[julia hana], %w[ivan kenji],
  %w[kenji lena], %w[lena hana], %w[julia kenji],
  # bridges between clusters — these are what PageRank rewards
  %w[dave erin], %w[carol erin], %w[erin hana], %w[alice hana],
  %w[kenji alice], %w[grace julia]
].freeze

clear_collection(SocialNode)
PEOPLE.each { |id, name| SocialNode.create!(id: id, name: name) }
FOLLOWS.each { |from, to| SocialNode.graph_insert_edge(from: from, to: to, type: "follows") }

puts "==> metrics (timeseries) — 48h of host telemetry"
# The TIME_KEY column is `timestamp`, and INSERT takes epoch milliseconds.
# Raw autocommit INSERTs on purpose: AR's transaction-wrapped insert
# into a timeseries collection trips NodeDB's MVCC.
HOSTS = {
  "web-01" => { base: 0.35, swing: 0.30, noise: 0.05 },
  "web-02" => { base: 0.30, swing: 0.28, noise: 0.05 },
  "db-01"  => { base: 0.62, swing: 0.15, noise: 0.03 }
}.freeze

HOUR_MS = 3_600_000
now_ms  = (Time.now.utc.to_i / 3600) * 3600 * 1000
rng     = Random.new(20_260_728) # fixed seed: same shape on every run

metric_rows = HOSTS.flat_map do |host, shape|
  48.downto(1).map do |hours_ago|
    at   = now_ms - (hours_ago * HOUR_MS)
    hour = Time.at(at / 1000).utc.hour
    # Diurnal curve, busiest mid-afternoon UTC, plus a little noise.
    load = shape[:base] +
           shape[:swing] * Math.sin((hour - 3) / 24.0 * 2 * Math::PI).abs +
           rng.rand(-shape[:noise]..shape[:noise])
    [ at, host, load.clamp(0.01, 0.99).round(3) ]
  end
end

# TRUNCATE, because DELETE is rejected on a timeseries collection.
conn.execute("TRUNCATE metrics")
metric_rows.each_slice(50) do |slice|
  values = slice.map { |at, host, value| "(#{at}, #{conn.quote(host)}, #{value})" }.join(", ")
  conn.execute("INSERT INTO metrics (timestamp, host, value) VALUES #{values}")
end
# TRUNCATE emptied the continuous aggregate too. Fold the new rows now,
# not at the next periodic refresh.
Metric.refresh_hourly!

puts "==> page_views (columnar) — web analytics rollup"
# path => [typical load time in ms, typical response size in bytes]
PAGES = {
  "/"        => [ 120,  48_000 ],
  "/pricing" => [ 140,  62_000 ],
  "/docs"    => [ 210, 180_000 ],
  "/blog"    => [ 260, 240_000 ],
  "/signup"  => [ 340,  36_000 ]
}.freeze
# Distance from the origin region stretches the load time. Phones get lighter pages.
COUNTRY_SLOWDOWN = { "MY" => 1.0, "SG" => 0.9, "ID" => 1.4, "US" => 2.2 }.freeze
DEVICE_SLOWDOWN  = { "desktop" => 1.0, "mobile" => 1.3, "tablet" => 1.1 }.freeze
DEVICE_WEIGHT    = { "desktop" => 1.0, "mobile" => 0.6, "tablet" => 0.8 }.freeze
VIEWS_PER_COMBO  = 4

view_rng = Random.new(20_261_211) # fixed seed: same rows on every run

# Every path, country and device combination gets the same number of views.
page_view_rows = PAGES.flat_map do |path, (base_ms, base_bytes)|
  PageView::COUNTRIES.product(PageView::DEVICES).flat_map do |country, device|
    Array.new(VIEWS_PER_COMBO) do
      latency = base_ms * COUNTRY_SLOWDOWN[country] * DEVICE_SLOWDOWN[device] * view_rng.rand(0.7..1.5)
      weight  = base_bytes * DEVICE_WEIGHT[device] * view_rng.rand(0.9..1.1)
      { path: path, country: country, device: device, latency_ms: latency.round(1), bytes: weight.round }
    end
  end
end
page_view_rows = page_view_rows.each_with_index.map { |row, i| { id: format("pv_%04d", i + 1) }.merge(row) }

# Columnar INSERTs carry `id`, so the rows set it. Batches of 60 keep each
# statement small.
clear_collection(PageView)
page_view_rows.each_slice(60) { |batch| PageView.transaction { PageView.insert_all(batch) } }

puts "==> elevation (array) — terrain survey grid"
# Migration 015 creates the array. An insert at existing coordinates overwrites
# the cell, so a re-seed rewrites the same cells. Column lon 29 stays empty.
ElevationGrid.seed!

puts "==> embeddings (vector engine, dim 3) — semantic catalog"
Embedding::SAMPLES.each do |s|
  conn.execute("DELETE FROM embeddings WHERE id = #{conn.quote(s[:id])}") rescue nil
  Embedding.insert_vector(id: s[:id], title: s[:title], topic: s[:topic], vec: s[:vec])
end
# A row delete removes the edges into the row, so the citations go in after the rows.
GraphRag.ensure_edges!

puts "==> sparse_docs (SPARSEVECTOR) — support articles with weighted keywords"
# The model computes each doc's terms vector from its title and body.
clear_collection(SparseDoc)
SparseDoc.seed!

puts "==> crdt_notes (CRDT collection) — survey field notes"
# The samples update in place, so an unchanged one sends no write. Other notes
# go, one id at a time.
(CrdtNote.pluck(:id) - CrdtNote::SAMPLES.map { |s| s[:id] }).each { |id| CrdtNote.where(id: id).delete_all }
CrdtNote.seed!

puts "==> feed_orders (change stream) — live order feed with three consumer groups"
# The stream goes first and comes back empty, so every station starts with the
# events of these writes only.
FeedStation.drop!
[ FeedOrder, FeedReceipt ].each { |model| clear_collection(model) }
FeedStation.ensure!
FeedOrder.place!(6).first(3).each { |id| FeedOrder.advance!(id, "cooking") }

puts "==> kv_sessions — sessions with a TTL, a counter and config state"
KvSession.all.each { |row| KvSession.kv_delete(row.key) }
# Sessions expire on their own: NodeDB drops the key when the TTL runs out.
{
  "session:u42" => '{"user_id":42,"email":"alice@example.com","role":"admin"}',
  "session:u77" => '{"user_id":77,"email":"bob@example.com","role":"member"}'
}.each { |key, value| KvSession.kv_set(key, value, ttl: 86_400) }
# The counter is plain decimal text, the form KV_INCR reads and writes.
KvSession.kv_set(KvSession::COUNTER_KEY, "1287")
{
  "feature:flags"      => '{"new_ui":true,"beta_search":true,"legacy_export":false}',
  "cache:pricing:v3"   => '{"starter":0,"team":49,"scale":199}',
  "job:nightly_rollup" => '{"last_run":"2026-07-28T03:00Z","status":"ok","duration_s":412}',
  "banner:maintenance" => '{"active":false,"message":""}'
}.each { |key, value| KvSession.kv_set(key, value) }

puts "==> stored_files (metadata in document_strict, body in kv)"
REPORTS = [
  [ "incident-2026-07-14.md", "text/markdown",
   "# Incident 2026-07-14\n\nElevated error rate on web-02 for 18 minutes.\n" \
   "Cause: connection pool exhaustion after a deploy doubled instance count.\n" \
   "Fix: pooler max_connections raised, autoscale ceiling capped.\n" ],
  [ "capacity-q3.csv", "text/csv",
   "region,instances,p95_ms,monthly_usd\nap-southeast,12,180,1420\n" \
   "eu-west,8,150,980\nus-east,20,120,2310\n" ],
  [ "retention-policy.txt", "text/plain",
   "Telemetry: 30 days full resolution, 13 months rolled up.\n" \
   "Audit log: retained indefinitely, bitemporal.\nBuild artifacts: 90 days.\n" ]
].freeze

StoredFile.all.each(&:purge!)
REPORTS.each do |filename, content_type, body|
  record = StoredFile.create!(
    filename:     filename,
    content_type: content_type,
    byte_size:    body.bytesize,
    uploaded_at:  Time.current.utc.iso8601
  )
  FileBlob.write(record.id, body)
end

puts "==> audit_logs (bitemporal) — deploy trail, two entries corrected"
TRAIL = [
  [ "alice", "deploy",        "platform/api@v128",  '{"env":"production","duration_s":94}' ],
  [ "bob",   "rollback",      "platform/api@v127",  '{"env":"production","reason":"error rate"}' ],
  [ "carol", "secret.rotate", "DATABASE_URL",       '{"env":"production"}' ],
  [ "dave",  "user.invite",   "erin@example.com",   '{"role":"member"}' ],
  [ "erin",  "deploy",        "platform/web@v311",  '{"env":"preview","pr":482}' ],
  [ "frank", "scale",         "web-02",             '{"from":4,"to":8}' ],
  [ "grace", "flag.enable",   "beta_search",        '{"rollout_pct":25}' ],
  [ "hana",  "db.migrate",    "20260726_add_index", '{"env":"production","rows":1840000}' ],
  [ "ivan",  "user.suspend",  "julia@example.com",  '{"reason":"offboarding"}' ],
  [ "kenji", "flag.disable",  "legacy_export",      '{"rollout_pct":0}' ]
].freeze

if already_seeded?(conn, "audit_logs", "actor = 'alice'")
  puts "    skipped — already seeded (each delete would leave a tombstone version behind)"
else
  trail_start = Time.current.utc - (3 * TRAIL.size).hours
  TRAIL.each_with_index do |(actor, action, target, context), i|
    AuditLog.record!(actor: actor, action: action, target: target, context: context,
                     recorded_at: (trail_start + (i * 3).hours).iso8601)
  end

  # Two corrections, so the bitemporal history has something to show:
  # the current state of these rows differs from their first version.
  AuditLog.where(actor: "frank", action: "scale").each do |log|
    log.update!(context: '{"from":4,"to":12,"note":"corrected: ceiling raised again"}')
  end
  AuditLog.where(actor: "grace", action: "flag.enable").each do |log|
    log.update!(context: '{"rollout_pct":100,"note":"corrected: full rollout same day"}')
  end
end

puts "==> pickups (spatial) — taxi pickups for the heat map"
Pickup.seed!

puts "==> rate_plans (valid time + bitemporal) — effective-dated pricing"
ValidTimeDemo.reset!

puts "==> rls_notes (row-level security) — per-user notes with own_rows policy"
clear_collection(RlsNote)
RlsUser.ensure_demo!

puts "==> profiles (typeguards) — schemaless profiles ready to graduate"
PROFILES = [
  { "email" => "alice@example.com", "age" => "31", "role" => "admin" },
  { "email" => "bob@example.com",   "age" => "28", "role" => "" },
  { "email" => "carol@example.com", "age" => "35", "role" => "editor" }
].freeze

TypeguardDemo.reset!
PROFILES.each do |attrs|
  error = TypeguardDemo.add!(attrs)
  raise "Failed to seed profile #{attrs['email']}: #{error}" if error
end

puts "==> stock_items (procedures & triggers) — warehouse stock + audit trigger"
Warehouse.reset!

puts "==> dispatch_events (topics & cron) — durable topic, consumer groups and heartbeat"
dispatch = Dispatch.demo
dispatch.ensure!
dispatch.trim!
if dispatch.groups.all? { |group| dispatch.pending(group).empty? }
  [ "order.placed #1001", "order.shipped #1001" ].each do |message|
    error = dispatch.publish!(message)
    raise "Failed to publish #{message}: #{error}" if error
  end
end

# Tenants are provision-only (no DROP TENANT), so they stay on-demand at /tenants.

puts
puts "Seed counts:"
puts "  articles      : #{Article.count}"
puts "  posts         : #{Post.count}"
puts "  locations     : #{Location.count}"
puts "  social_nodes  : #{SocialNode.count} " \
     "(#{FOLLOWS.size} follow edges)"
puts "  metrics       : #{conn.select_value('SELECT count(*) FROM metrics')} " \
     "(#{metric_rows.size} seeded across #{HOSTS.size} hosts)"
puts "  page_views    : #{PageView.count} " \
     "(#{page_view_rows.size} seeded across #{PAGES.size} paths)"
puts "  elevation     : #{ElevationGrid.cell_count} " \
     "(#{ElevationGrid.seed_cells.size} seeded cells of #{ElevationGrid::SIZE**2})"
puts "  embeddings    : #{Embedding::SAMPLES.size} seeded across #{Embedding::TOPICS.size} topics"
puts "  sparse_docs   : #{SparseDoc.count} (#{SparseDoc::SAMPLES.size} seeded)"
puts "  crdt_notes    : #{CrdtNote.count} (#{CrdtNote::SAMPLES.size} seeded)"
puts "  feed_orders   : #{FeedOrder.count}"
puts "  kv_sessions   : #{conn.execute('SELECT key FROM kv_sessions').to_a.size}"
puts "  stored_files  : #{StoredFile.count}"
puts "  pickups       : #{Pickup.count}"
puts "  rate_plans    : #{ValidTimeDemo.count} (#{ValidTimeDemo.versions.size} versions)"
puts "  rls_notes     : #{RlsNote.count} (#{RlsUser.demo.size} demo users)"
puts "  profiles      : #{TypeguardDemo.count} (schemaless + typeguard)"
puts "  stock_items   : #{Warehouse.count} (#{Warehouse.procedures.size} procedures, #{Warehouse.triggers.size} trigger)"
puts "  topics        : #{dispatch.beat_count} heartbeats (#{dispatch.groups.size} consumer groups)"
puts "  audit_logs    : #{AuditLog.count} " \
     "(#{AuditLog.versions.size} versions)"
puts
puts "Done."
