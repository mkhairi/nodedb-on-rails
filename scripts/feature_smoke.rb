# Exercise every NodeDB engine end-to-end through the Rails sample app.
# Run: mise x -- bundle exec ruby bin/rails runner scripts/feature_smoke.rb
#
# Each section is independent; failures are captured and printed at the end
# so partial coverage still surfaces.

require "json"
require "securerandom"

class FeatureSmoke
  Result = Struct.new(:name, :status, :detail)

  def initialize
    @results = []
    @conn = ActiveRecord::Base.connection
  end

  def run
    setup
    sections.each { |sym| call_section(sym) }
    teardown
    report
    failed_count.zero?
  end

  private

  def sections
    %i[
      section_collections_listing
      section_document_crud
      section_kv_engine
      section_timeseries_engine
      section_continuous_aggregate
      section_columnar_engine
      section_array_engine
      section_graph_engine
      section_graph_algorithms
      section_spatial_engine
      section_fts_engine
      section_vector_engine
      section_hybrid_search
      section_sparse_search
      section_crdt_notes
      section_order_feed
      section_idiomatic_where
      section_natural_key_pk
      section_bitemporal_audit
      section_stored_files
      section_tenants
      section_rls
      section_typeguards
      section_valid_time
      section_procedures
      section_spatial_heat
      section_topics_cron
      section_wire_protocols
      section_audit_chain
      section_graphrag
    ]
  end

  def call_section(sym)
    send(sym)
  rescue => e
    record(sym.to_s, :error, "#{e.class}: #{e.message[0, 200]}")
  end

  def record(name, status, detail = nil)
    @results << Result.new(name, status, detail)
    glyph = { ok: "PASS", fail: "FAIL", error: "ERR ", skip: "SKIP" }.fetch(status)
    puts "  [#{glyph}] #{name}#{detail ? " - #{detail}" : ''}"
  end

  MIGRATIONS = [
    [ "001_create_articles.rb",  "CreateArticles",  "articles" ],
    [ "002_create_social.rb",    "CreateSocial",    "social_nodes" ],
    [ "003_create_metrics.rb",   "CreateMetrics",   "metrics" ],
    [ "004_create_sessions.rb",  "CreateSessions",  "kv_sessions" ],
    [ "005_create_locations.rb", "CreateLocations", "locations" ],
    [ "006_create_posts.rb",     "CreatePosts",     "posts" ]
  ].freeze

  def setup
    puts "=== feature_smoke setup ==="
    MIGRATIONS.each do |file, const, name|
      load Rails.root.join("db/migrate/#{file}")
      next if @conn.collections.include?(name)
      Object.const_get(const).new.migrate(:up)
      puts "  migrated #{const}"
    rescue => e
      puts "  setup #{const}: #{e.message[0, 120]}"
    end
    migrate_columns
  end

  # Column migrations: the collection exists already, so check the column.
  def migrate_columns
    [ [ "011_add_workflow_to_articles.rb", "AddWorkflowToArticles" ],
     [ "012_add_topic_to_posts.rb",       "AddTopicToPosts" ] ].each do |file, const|
      load Rails.root.join("db/migrate/#{file}")
      Object.const_get(const).new.migrate(:up)
    rescue => e
      puts "  setup #{const}: #{e.message[0, 120]}"
    end
    [ Article, Post ].each(&:reset_column_information)
  end

  def teardown
    # Leave collections in place so subsequent runs are idempotent.
  end

  def report
    puts
    puts "=== feature_smoke report ==="
    grouped = @results.group_by(&:status)
    %i[ok fail error skip].each do |s|
      next unless grouped[s]
      puts "  #{s}: #{grouped[s].size}"
    end
    puts "  total: #{@results.size}"
    return if failed_count.zero?
    puts
    puts "=== failures ==="
    @results.each do |r|
      next unless %i[fail error].include?(r.status)
      puts "  - #{r.name}: #{r.detail}"
    end
  end

  def failed_count
    @results.count { |r| %i[fail error].include?(r.status) }
  end

  # ---- sections ------------------------------------------------------------

  def section_collections_listing
    puts
    puts "=== Collections listing ==="
    cs = @conn.collections
    expected = %w[articles social_nodes metrics kv_sessions locations posts]
    missing = expected - cs
    if missing.empty?
      record("collections.expected_present", :ok, "#{cs.size} collections")
    else
      record("collections.expected_present", :fail, "missing: #{missing.inspect}")
    end
  end

  def section_document_crud
    puts
    puts "=== Document (strict) CRUD ==="
    Article.where(title: [ "smoke_create", "smoke_update" ]).each(&:destroy) rescue nil
    a = Article.create!(title: "smoke_create", body: "body-#{SecureRandom.hex(4)}")
    record("document.create", a.persisted? ? :ok : :fail, "id=#{a.id}")
    found = Article.find(a.id)
    record("document.find_by_id", (found.title == "smoke_create" ? :ok : :fail), found.title.inspect)
    a.update!(title: "smoke_update")
    record("document.update", (Article.find(a.id).title == "smoke_update" ? :ok : :fail))
    record("document.status_default", (Article.find(a.id).status == "draft" ? :ok : :fail), Article.find(a.id).status.inspect)
    a.update!(status: "review", section: "smoke")
    hits = Article.workflow(status: "review", section: "smoke").map(&:id)
    record("document.workflow_filter", (hits == [ a.id ] ? :ok : :fail), "rows=#{hits.size}")
    counts = Article.status_counts
    record("document.status_counts", (counts["review"].to_i >= 1 && counts.values.sum == Article.count ? :ok : :fail), counts.inspect)
    fields = Article.schema_rows.map { |r| r["field"] }
    record("document.describe", ((%w[id title body status section] - fields).empty? ? :ok : :fail), fields.inspect)
    a.destroy
    record("document.destroy", (Article.where(id: a.id).to_a.empty? ? :ok : :fail))
  end

  def section_kv_engine
    puts
    puts "=== KV engine ==="
    key = "smoke_#{SecureRandom.hex(4)}"
    KvSession.kv_set(key, "token-xyz")
    record("kv.set+get", (KvSession.kv_get(key) == "token-xyz" ? :ok : :fail), KvSession.kv_get(key).inspect)
    record("kv.exists?", (KvSession.kv_exists?(key) ? :ok : :fail))
    KvSession.kv_delete(key)
    record("kv.delete", (KvSession.kv_exists?(key) ? :fail : :ok))

    KvSession.kv_set(key, "expiring", ttl: 1)
    seen = KvSession.kv_get(key)
    # Query cache off: expiry is not a write, so a cached read goes stale.
    expired = @conn.uncached do
      deadline = Time.now + 10
      sleep 0.25 while KvSession.kv_exists?(key) && Time.now < deadline
      !KvSession.kv_exists?(key)
    end
    record("kv.ttl_expiry", (seen == "expiring" && expired ? :ok : :fail), "before=#{seen.inspect}")

    counter = "smoke_counter_#{SecureRandom.hex(4)}"
    values = [ KvSession.incr!(counter), KvSession.incr!(counter), KvSession.incr!(counter, 5) ]
    record("kv.incr", (values == [ 1, 2, 7 ] ? :ok : :fail), values.inspect)
    KvSession.kv_delete(counter)

    user = "smoke_#{SecureRandom.hex(4)}"
    allowed = Array.new(KvSession::RATE_LIMIT + 1) { KvSession.rate_check!(user)["allowed"] }
    budget  = KvSession.rate_remaining(user)
    record("kv.rate_gate",
           (allowed == [ true ] * KvSession::RATE_LIMIT + [ false ] && budget["remaining"] == 0 ? :ok : :fail),
           "allowed=#{allowed.count(true)} remaining=#{budget['remaining']}")
    KvSession.rate_reset!(user)
  end

  def section_timeseries_engine
    puts
    puts "=== Timeseries engine ==="
    now = Time.now
    @conn.execute(
      "INSERT INTO metrics (timestamp, host, value) VALUES " \
      "('#{now.utc.iso8601}', 'web-01', 1.5), " \
      "('#{(now - 60).utc.iso8601}', 'web-01', 1.7)"
    )
    rows = @conn.execute("SELECT host, value FROM metrics WHERE host = 'web-01'").to_a
    record("timeseries.insert", rows.any? ? :ok : :fail, "rows=#{rows.size}")
    bucket_sql = NodeDB::SQL::Timeseries.time_bucket("1 minute", as: :bucket)
    rows = @conn.execute("SELECT #{bucket_sql}, host FROM metrics WHERE host = 'web-01' GROUP BY bucket, host").to_a rescue (record("timeseries.time_bucket", :error, "#{$!.class}: #{$!.message[0, 120]}"); nil)
    record("timeseries.time_bucket", rows&.any? ? :ok : :fail, "rows=#{rows&.size}") if rows

    rollup = @conn.select_all(Metric.rollup_sql(bucket: "1 hour", since: now - 3600)).to_a
    web = rollup.select { |r| r["host"] == "web-01" }
    ok = web.any? && web.all? { |r| r["min_v"].to_f <= r["avg_v"].to_f && r["avg_v"].to_f <= r["max_v"].to_f } &&
         web.all? { |r| Metric.time_from(r["bucket"]).is_a?(Time) }
    record("timeseries.rollup", (ok ? :ok : :fail), "buckets=#{web.size}")
    summary = @conn.select_all(Metric.host_summary_sql(since: now - 3600)).to_a.find { |r| r["host"] == "web-01" }
    record("timeseries.host_summary", (summary && summary["max_v"].to_f >= 1.7 && summary["n"].to_i >= 2 ? :ok : :fail),
           summary.inspect[0, 100])
  end

  # The continuous aggregate metrics_hourly: after a refresh, its bucket for a
  # host unique to this run equals the raw time_bucket scan of the same rows.
  def section_continuous_aggregate
    puts
    puts "=== Continuous aggregate (metrics_hourly) ==="
    state = Metric.hourly_state
    record("continuous_aggregate.listed", (state && state["refresh_policy"].to_s.start_with?("Periodic") ? :ok : :fail),
           state.inspect[0, 120])

    host = "smoke-#{SecureRandom.hex(3)}"
    hour = (Time.now.utc - 3600).beginning_of_hour
    ms   = NodeDB::SQL::Timeseries.epoch_ms(hour)
    @conn.execute("INSERT INTO metrics (timestamp, host, value) VALUES " \
                  "(#{ms + 60_000}, '#{host}', 0.2), (#{ms + 120_000}, '#{host}', 0.6)")
    Metric.refresh_hourly!
    folded  = @conn.select_all(Metric.hourly_sql(since: hour - 1, hosts: [ host ])).to_a
    scanned = @conn.select_all(Metric.rollup_sql(bucket: "1 hour", since: hour, hosts: [ host ])).to_a
    ok = folded.size == 1 && scanned.size == 1 && folded.first["n"].to_i == 2 &&
         %w[min_v avg_v max_v].all? { |k| (folded.first[k].to_f - scanned.first[k].to_f).abs < 1e-9 }
    record("continuous_aggregate.fold", (ok ? :ok : :fail), "folded=#{folded.inspect[0, 80]} scanned=#{scanned.inspect[0, 80]}")
  end

  # Columnar engine: every INSERT carries `id`, and aggregates arrive as
  # strings. A marker path scopes each query to this run's three rows.
  def section_columnar_engine
    puts
    puts "=== Columnar engine ==="
    run    = SecureRandom.hex(3)
    marker = "/smoke-#{run}"
    ids    = %w[a b c].map { |k| "smk_pv_#{run}_#{k}" }
    load Rails.root.join("db/migrate/013_create_page_views.rb")
    CreatePageViews.new.migrate(:up) unless @conn.collections.include?("page_views")

    # The last row is slow, so the slow-view scan counts it.
    slow_ms = PageView::SLOW_MS + 100.0
    rows = [
      { country: "MY", device: "desktop", latency_ms: 100.0,   bytes: 1_000 },
      { country: "MY", device: "mobile",  latency_ms: 300.0,   bytes: 2_000 },
      { country: "SG", device: "mobile",  latency_ms: slow_ms, bytes: 3_000 }
    ]
    ids.zip(rows) { |id, attrs| PageView.create!(attrs.merge(id: id, path: marker)) }

    found = PageView.find(ids.first)
    ok = found.path == marker && found.country == "MY" && found.latency_ms.to_f == 100.0 && found.bytes.to_i == 1_000
    record("columnar.insert_read", (ok ? :ok : :fail), found.attributes.inspect[0, 100])

    sums = @conn.select_rows(
      "SELECT country, SUM(latency_ms) FROM page_views WHERE path = #{@conn.quote(marker)} GROUP BY country"
    ).to_h { |country, total| [ country, total.to_f ] }
    record("columnar.group_sum", (sums == { "MY" => 400.0, "SG" => slow_ms } ? :ok : :fail), sums.inspect)

    marked = @conn.select_value("SELECT COUNT(*) FROM page_views WHERE path = #{@conn.quote(marker)}").to_i
    slow   = PageView.slow_count
    record("columnar.filtered_count", (marked == 3 && slow >= 1 ? :ok : :fail), "marker=#{marked} slow=#{slow}")
  ensure
    # One id per statement: NodeDB rejects a multi-key predicate DELETE.
    ids.to_a.each { |id| @conn.execute("DELETE FROM page_views WHERE id = #{@conn.quote(id)}") rescue nil }
  end

  # Array engine: the adapter has no helper for array reads and writes, so
  # ElevationGrid sends raw SQL. A throwaway array keeps the demo terrain untouched. Cell B and cell C
  # share lat 3, so the per-lat mean has a hand-computed value to check.
  def section_array_engine
    puts
    puts "=== Array engine ==="
    name   = "smoke_arr_#{SecureRandom.hex(3)}"
    domain = ElevationGrid::DOMAIN
    ElevationGrid.create!(name: name)
    ElevationGrid.upsert_cells([ [ 1, 2, 10.0, "ridge" ], [ 1, 3, 20.0, "slope" ], [ 5, 3, 30.0, "plain" ] ], name: name)

    # The window holds cells A and B. Cell C sits at lon 5, outside it.
    inside = ElevationGrid.slice(lon: 0..2, lat: domain, name: name)
    record("array.slice_window", (inside == [ [ 1, 2, 10.0, "ridge" ], [ 1, 3, 20.0, "slope" ] ] ? :ok : :fail), inside.inspect[0, 100])

    means = ElevationGrid.band_stats(by: "lat", lon: domain, lat: domain, name: name).to_h { |row| [ row[:band], row[:mean] ] }
    ok = means.keys == [ 2, 3 ] && (means[2] - 10.0).abs < 1e-6 && (means[3] - 25.0).abs < 1e-6
    record("array.agg_by_dim", (ok ? :ok : :fail), means.inspect)

    # A second write at the coordinates of cell A overwrites it.
    ElevationGrid.upsert_cells([ [ 1, 2, 12.0, "ridge" ] ], name: name)
    count  = ElevationGrid.cell_count(name: name)
    height = ElevationGrid.slice(lon: 0..2, lat: domain, name: name).find { |lon, lat, *| lon == 1 && lat == 2 }&.at(2)
    ElevationGrid.delete_cell(1, 3, name: name)
    after_delete = ElevationGrid.cell_count(name: name)
    ok = count == 3 && height == 12.0 && after_delete == 2
    record("array.upsert_delete", (ok ? :ok : :fail), "count=#{count} height=#{height.inspect} after_delete=#{after_delete}")

    listed = @conn.collections.include?(name)
    ElevationGrid.drop!(name: name)
    gone = !@conn.collections.include?(name)
    record("array.drop", (listed && gone ? :ok : :fail), "listed_before=#{listed} gone=#{gone}")
  ensure
    ElevationGrid.drop!(name: name) rescue nil
  end

  def section_graph_engine
    puts
    puts "=== Graph engine ==="
    @conn.execute(
      "INSERT INTO social_nodes (id, name) VALUES " \
      "('alice', 'Alice'), ('bob', 'Bob'), ('carol', 'Carol') " \
    ) rescue nil
    SocialNode.graph_insert_edge(from: "alice", to: "bob",   type: "follows")
    SocialNode.graph_insert_edge(from: "bob",   to: "carol", type: "follows")
    record("graph.insert_edge", :ok)

    nodes = SocialNode.graph_traverse(from: "alice", depth: 1)
    record("graph.traverse_d1", (nodes.include?("bob") ? :ok : :fail), nodes.inspect)

    nodes2 = SocialNode.graph_traverse(from: "alice", depth: 2)
    record("graph.traverse_d2", (nodes2.include?("carol") ? :ok : :fail), nodes2.inspect)

    path = SocialNode.shortest_path("alice", "carol")
    record("graph.shortest_path", (path.first == "alice" && path.last == "carol" && path.size.between?(2, 3) ? :ok : :fail), path.inspect)

    SocialNode.graph_insert_edge(from: "alice", to: "carol", type: "follows")
    mutual = SocialNode.mutual_follows("alice", "bob")
    record("graph.mutual_follows", (mutual.include?("carol") ? :ok : :fail), mutual.inspect)

    pr = SocialNode.graph_algo(:pagerank, damping: 0.85, iterations: 10, tolerance: 1e-4)
    record("graph.pagerank", (pr.length > 0 ? :ok : :fail), "rows=#{pr.length}")
  end

  # Louvain and WCC over two run-unique triangles that join nothing else.
  def section_graph_algorithms
    puts
    puts "=== Graph algorithms (Louvain + WCC) ==="
    tag = SecureRandom.hex(3)
    triangles = Array.new(2) { |i| %w[a b c].map { |k| "smoke_tri#{i}_#{k}_#{tag}" } }
    before = SocialNode.component_count
    triangles.each do |ids|
      ids.each { |id| SocialNode.create!(id: id, name: id) }
      ids.zip(ids.rotate).each { |from, to| SocialNode.graph_insert_edge(from: from, to: to, type: "follows") }
    end
    groups = SocialNode.communities[:groups]
    record("graph_algo.louvain", (triangles.all? { |ids| groups.include?(ids.sort) } ? :ok : :fail), "groups=#{groups.size}")
    after = SocialNode.component_count
    record("graph_algo.wcc", (after == before + 2 ? :ok : :fail), "before=#{before} after=#{after}")
  ensure
    triangles&.each do |ids|
      ids.zip(ids.rotate).each { |from, to| SocialNode.graph_delete_edge(from: from, to: to, type: "follows") rescue nil }
      SocialNode.where(id: ids).delete_all
    end
  end

  # Idiomatic AR hash-conditions — silently returned empty on older
  # upstream builds; this section is the regression canary at the app
  # level.
  def section_idiomatic_where
    puts
    puts "=== Idiomatic ActiveRecord (hash-where / conditional count) ==="
    Article.where(title: "smoke_where").each(&:destroy)
    a = Article.create!(title: "smoke_where", body: "dequalifier canary")
    found = Article.where(title: "smoke_where").to_a
    record("ar.hash_where", (found.map(&:id) == [ a.id ] ? :ok : :fail), "rows=#{found.size}")
    record("ar.conditional_count", (Article.where(title: "smoke_where").count == 1 ? :ok : :fail))
    record("ar.find_by", (Article.find_by(title: "smoke_where")&.id == a.id ? :ok : :fail))
    a.destroy
  end

  # Natural-key PRIMARY KEY on a non-`id` column — second INSERT used to
  # collide on an empty internal id (fixed upstream on 3a06321e).
  def section_natural_key_pk
    puts
    puts "=== Natural-key PK (document_strict, non-id column) ==="
    coll = "smoke_sku_#{SecureRandom.hex(3)}"
    @conn.create_collection(coll, engine: :document_strict, id: false) do |t|
      t.text :sku, primary_key: true
      t.text :label
    end
    @conn.execute("INSERT INTO #{coll} (sku, label) VALUES ('sku-a', 'first')")
    @conn.execute("INSERT INTO #{coll} (sku, label) VALUES ('sku-b', 'second')")
    rows = @conn.select_all("SELECT sku FROM #{coll}").to_a
    record("natural_pk.two_inserts", (rows.size == 2 ? :ok : :fail), "rows=#{rows.size}")
    begin
      @conn.execute("INSERT INTO #{coll} (sku, label) VALUES ('sku-a', 'dupe')")
      record("natural_pk.dup_rejected", :fail, "duplicate accepted")
    rescue ActiveRecord::StatementInvalid
      record("natural_pk.dup_rejected", :ok)
    end
  ensure
    @conn.execute("DROP COLLECTION #{coll} PURGE") rescue nil
  end

  # BITEMPORAL collection: plain AR writes (txn-safe on current
  # upstream) + AS OF SYSTEM TIME NULL history via NodeDB::Bitemporal.
  def section_bitemporal_audit
    puts
    puts "=== Bitemporal audit log ==="
    load Rails.root.join("db/migrate/008_create_audit_logs.rb")
    CreateAuditLogs.new.migrate(:up) unless @conn.collections.include?("audit_logs")

    marker = "smoke_#{SecureRandom.hex(4)}"
    AuditLog.record!(actor: marker, action: "created", target: "/a", context: "{}", recorded_at: Time.current.iso8601)
    AuditLog.record!(actor: marker, action: "updated", target: "/a", context: "{}", recorded_at: Time.current.iso8601)

    current = AuditLog.where(actor: marker).to_a
    record("bitemporal.model_read", (current.size == 2 ? :ok : :fail), "rows=#{current.size}")

    versions = AuditLog.versions.select { |v| v["actor"] == marker }
    record("bitemporal.versions", (versions.size >= 2 && versions.all? { |v| v.key?("_ts_system") } ? :ok : :fail),
           "versions=#{versions.size}")

    entry = current.first
    entry.update!(context: '{"corrected":true}')
    trail = AuditLog.trail(entry.id)
    record("bitemporal.trail", (trail.map { |v| v["context"] } == [ "{}", '{"corrected":true}' ] ? :ok : :fail),
           "versions=#{trail.size}")
    seen = trail.map { |v| AuditLog.rows_as_of(v["_ts_system"].to_i).find { |row| row["id"] == entry.id }&.fetch("context") }
    record("bitemporal.as_of", (seen == [ "{}", '{"corrected":true}' ] ? :ok : :fail), seen.inspect)
  ensure
    # Removes the current rows. Earlier versions stay in the history.
    AuditLog.where(actor: marker).each(&:destroy) if marker
  end

  # File store: metadata in document_strict, body in kv. The usage
  # query sums the metadata by content type.
  def section_stored_files
    puts
    puts "=== Stored files ==="
    load Rails.root.join("db/migrate/010_create_stored_files.rb")
    CreateStoredFiles.new.migrate(:up) unless @conn.collections.include?("stored_files")

    type  = "text/x-smoke-#{SecureRandom.hex(3)}"
    files = %w[aaaa bbbbbb].map do |body|
      record = StoredFile.create!(filename: "smoke.txt", content_type: type, byte_size: body.bytesize,
                                  uploaded_at: Time.current.utc.iso8601)
      FileBlob.write(record.id, body)
      record
    end
    record("files.roundtrip", (files.map(&:body) == %w[aaaa bbbbbb] ? :ok : :fail))
    row = StoredFile.usage.find { |r| r["content_type"] == type }
    record("files.usage_by_type", (row && [ row["files"].to_i, row["bytes"].to_i ] == [ 2, 10 ] ? :ok : :fail), row.inspect[0, 100])
  ensure
    files.to_a.each(&:purge!)
  end

  # Multi-tenancy: CREATE TENANT + tenant-bound user; the tenant
  # session (fresh pgwire connection as that user) must be isolated
  # from the default tenant's collections. A fixed tenant is reused
  # across runs — provision-only, no retire (tenants become
  # undroppable once their built-in admin inherits ownership).
  def section_tenants
    puts
    puts "=== Tenants ==="
    load Rails.root.join("db/migrate/009_create_tenant_registry.rb")
    CreateTenantRegistry.new.migrate(:up) unless @conn.collections.include?("tenant_registry")

    name = "smoke_tenant"
    tenant = Tenant.find_or_provision!(name)
    record("tenants.provision", (tenant.persisted? ? :ok : :fail), "user=#{tenant.username}")

    session = tenant.session
    marker = "smoke note #{SecureRandom.hex(3)}"
    session.add_note!(marker)
    notes = session.notes
    record("tenants.scoped_write", (notes.any? { |n| n["body"] == marker } ? :ok : :fail),
           "notes=#{notes.size}")

    record("tenants.isolation", (session.isolation_error ? :ok : :fail),
           session.isolation_error.to_s[0, 80])

    counters = tenant.counters
    record("tenants.counters", (counters && counters["name"] == name ? :ok : :fail),
           "requests=#{counters&.fetch('total_requests', nil)}")
  end

  def section_rls
    puts
    puts "=== Row-level security ==="
    RlsUser.ensure_demo!
    alice = RlsUser.find_by(id: "rls_alice")

    owners = alice.session.notes.map { |n| n["owner"] }.uniq
    record("rls.scoped_read", (owners == [ "rls_alice" ] ? :ok : :fail), "owners=#{owners.inspect}")

    hidden = alice.session.foreign_read_count("seed-rls_bob-0")
    record("rls.foreign_hidden", (hidden.zero? ? :ok : :fail), "visible=#{hidden}")

    refused = begin
      alice.session.send(:with_conn) do |c|
        c.exec_params(
          "INSERT INTO rls_notes (id, owner, body, created_at) VALUES ($1, $2, $3, $4)",
          [ "smoke-forged-#{SecureRandom.hex(3)}", "rls_bob", "x", Time.current.iso8601 ]
        )
      end
      false
    rescue PG::InsufficientPrivilege
      true
    end
    record("rls.forged_write_refused", (refused ? :ok : :fail))
  end

  def section_typeguards
    puts
    puts "=== Typeguards + schema graduation ==="
    TypeguardDemo.reset!
    fields = TypeguardDemo.typeguards.map { |g| g["field"] }
    record("typeguard.guard", (fields == %w[email age role] ? :ok : :fail), "fields=#{fields.inspect}")

    record("typeguard.accept", (TypeguardDemo.add!("email" => "a@b.com", "age" => "20").nil? ? :ok : :fail))
    reject = TypeguardDemo.add!("email" => "", "age" => "20")
    record("typeguard.reject", (reject.to_s.match?(/required/i) ? :ok : :fail), reject.to_s[0, 60])

    err = TypeguardDemo.graduate!
    record("typeguard.graduate", (err.nil? && TypeguardDemo.strict? ? :ok : :fail), err.to_s[0, 80])
  ensure
    # Leave profiles schemaless: dev and test share the default database,
    # and a graduated collection would drift the schema dump.
    TypeguardDemo.reset!
  end

  def section_valid_time
    puts
    puts "=== Valid time (bitemporal AS OF VALID TIME) ==="
    ValidTimeDemo.reset!
    now = Time.current.to_i * 1000
    record("valid_time.seed", (ValidTimeDemo.count == 3 ? :ok : :fail), "plans=#{ValidTimeDemo.count}")

    now_ids = ValidTimeDemo.plans_as_of(now).map { |r| r["id"] }
    record("valid_time.future_hidden", (now_ids == %w[starter pro] ? :ok : :fail), "ids=#{now_ids.inspect}")

    future_ids = ValidTimeDemo.plans_as_of(now + (60 * ValidTimeDemo::DAY_MS)).map { |r| r["id"] }
    record("valid_time.future_shown", (future_ids.include?("ent") ? :ok : :fail), "ids=#{future_ids.inspect}")

    before = ValidTimeDemo.before_correction_ms
    pro = ValidTimeDemo.plans_as_of(now, before).find { |r| r["id"] == "pro" }
    record("valid_time.system_axis", (pro && pro["price"].to_i == 30 ? :ok : :fail), "pro=#{pro&.dig('price')}")
  end

  def section_procedures
    puts
    puts "=== Procedures + triggers ==="
    Warehouse.reset!
    names = Warehouse.procedures.map { |r| r["name"] }.sort
    record("procedures.installed", (names == %w[move_stock receive_pallets] && Warehouse.triggers.any? ? :ok : :fail), "procedures=#{names.inspect}")

    err = Warehouse.move!("bolts", "washers", "4")
    moves = Warehouse.moves.map { |r| [ r["sku"], r["old_qty"].to_i, r["new_qty"].to_i ] }.sort
    record("procedures.call_and_trigger", (err.nil? && moves == [ [ "bolts", 40, 36 ], [ "washers", 0, 4 ] ] ? :ok : :fail), "err=#{err.inspect} moves=#{moves.inspect}")

    refused = Warehouse.move!("nuts", "bolts", "50")
    nuts = Warehouse.items.find { |r| r["id"] == "nuts" }&.dig("qty").to_i
    record("procedures.raise", (refused.to_s.include?("not enough stock") && nuts == 5 ? :ok : :fail), refused.to_s[0, 60])
  ensure
    # dev and test share the default database; leave the demo seeded.
    Warehouse.reset!
  end

  def section_spatial_heat
    puts
    puts "=== Spatial heat map (spatial engine + ST_Within + H3) ==="
    Pickup.seed!
    ring = Pickup::AREAS.fetch("Lower Manhattan")
    want = Pickup.seed_rows.select { |_, lng, lat| Pickup.inside?(ring, lng, lat) }.map(&:first).sort
    got = Pickup.search(ring)[:rows].map { |r| r["id"] }.sort
    record("spatial_heat.within", (want.any? && got == want ? :ok : :fail), "got=#{got.size} want=#{want.size}")

    total = Pickup.heat(Pickup::DEFAULT_RESOLUTION).sum { |cell| cell[:count] }
    record("spatial_heat.h3", (total == Pickup::TOTAL ? :ok : :fail), "cells sum=#{total}")

    plan = Pickup.plan(ring)
    record("spatial_heat.index", (plan.include?("Spatial(Scan") ? :ok : :fail), plan[0, 60])
  end

  # Run-unique topic, groups, schedule and collection, dropped afterwards:
  # the demo's own topic keeps its pending messages.
  def section_topics_cron
    puts
    puts "=== Topics + cron (durable topic, consumer groups, CREATE SCHEDULE) ==="
    tag = SecureRandom.hex(3)
    d = Dispatch.new(topic: "smoke_t_#{tag}", groups: [ "smoke_a_#{tag}", "smoke_b_#{tag}" ], schedule: "smoke_hb_#{tag}", beats: "smoke_beats_#{tag}")
    @conn.execute("CREATE COLLECTION #{d.beats}")
    d.ensure!

    d.publish!("one")
    d.publish!("two")
    a, b = d.groups
    err = d.commit!(a, d.pending(a).first&.sequence)
    left = [ d.pending(a).map(&:text), d.pending(b).map(&:text) ]
    record("topic.groups", (err.nil? && left == [ %w[two], %w[one two] ] ? :ok : :fail), "err=#{err.inspect} pending=#{left.inspect}")

    # A schedule runs once when it is created.
    beats, status = [], nil
    20.times do
      beats, status = d.heartbeats, d.schedule_row&.dig("last_status")
      break if beats.any? && status == "ok"
      sleep 0.25
    end
    record("cron.heartbeat", (beats.any? && status == "ok" ? :ok : :fail), "beats=#{beats.size} last_status=#{status.inspect}")
  ensure
    d&.drop!
  end

  # One run-unique kv_sessions key read over pgwire, native, RESP and HTTP.
  # RESP counts only when NODEDB_RESP_PORT names a port.
  def section_wire_protocols
    puts
    puts "=== Wire protocols (pgwire, native, RESP, HTTP) ==="
    key = "smoke:wire_#{SecureRandom.hex(3)}"
    @conn.execute("INSERT INTO kv_sessions (key, value) VALUES (#{@conn.quote(key)}, 'wire ✓')")
    legs = WireRead.all(key).index_by(&:protocol)
    want = WireRead.resp_port ? %w[pgwire native RESP HTTP] : %w[pgwire native HTTP]
    bad = want.reject { |name| legs[name].error.nil? && legs[name].value == "wire ✓" }
    resp = WireRead.resp_port ? "on" : "off"
    record("wire.protocols", (bad.empty? ? :ok : :fail), "resp=#{resp} bad=#{bad.map { |n| "#{n}: #{legs[n].error || legs[n].value.inspect}" }.inspect}")
  ensure
    @conn.execute("DELETE FROM kv_sessions WHERE key = #{@conn.quote(key)}") if key
  end

  def section_graphrag
    puts
    puts "=== GraphRAG (GRAPH RAG FUSION: vector + walk + BM25) ==="
    GraphRag.ensure_edges!
    hits = GraphRag.search(vector: [ 0.9, 0.1, 0.1 ], depth: 1, text: "retrieval")
    seed = hits.find { |h| h.vector_rank && h.id.start_with?("seed_") }
    walked = hits.select { |h| h.vector_rank.nil? && h.hop.to_i.positive? }
    text = hits.select(&:text_only?)
    ok = seed&.hop == 0 && walked.any? && text.any?
    record("graphrag.fusion", (ok ? :ok : :fail), "seed=#{seed&.id} hop=#{seed&.hop.inspect} walked=#{walked.map(&:id)} text=#{text.map(&:id)}")
  rescue => e
    record("graphrag.fusion", :error, "#{e.class}: #{e.message[0, 120]}")
  end

  def section_audit_chain
    puts
    puts "=== Audit chain (VERIFY_AUDIT_CHAIN per link) ==="
    chain = AuditChain.read
    links = chain[:links].to_a
    ok = chain[:error].nil? && links.size >= 2 && chain.dig(:verify, :status) == "VALID" &&
         links.first.status == :tail && links.drop(1).all? { |l| l.status == :linked }
    record("audit.chain", (ok ? :ok : :fail), chain[:error] || "verify=#{chain.dig(:verify, :status)} links=#{links.map(&:status).tally}")
  end

  # Sample app uses document_strict for locations, with lat/lon floats.
  # Distances come from ST_Distance over ST_Point(lon, lat). The geometry
  # probe below tracks the spatial engine's write path.
  def section_spatial_engine
    puts
    puts "=== Spatial engine (document_strict + ST_Distance) ==="
    begin
      coll = "smoke_geom_#{SecureRandom.hex(3)}"
      @conn.execute("CREATE COLLECTION #{coll} (id INT PRIMARY KEY, geom GEOMETRY, label TEXT) ENGINE = spatial")
      @conn.execute("INSERT INTO #{coll} (id, geom, label) VALUES (1, ST_MakePoint(101.6869, 3.1390), 'KL')")
      row = @conn.select_all("SELECT geom FROM #{coll}").to_a.first
      ok = row && row["geom"].to_s.include?("coordinates")
      record("spatial.geometry_write", (ok ? :ok : :fail), row&.fetch("geom").to_s[0, 60])
    rescue => e
      record("spatial.geometry_write", :error, "#{e.class}: #{e.message[0, 120]}")
    ensure
      @conn.execute("DROP COLLECTION #{coll} PURGE") rescue nil
    end
    begin
      @conn.execute("DELETE FROM locations WHERE id IN ('smk_nyc','smk_bos','smk_lax')") rescue nil
      @conn.execute(
        "INSERT INTO locations (id, name, lat, lon) VALUES " \
        "('smk_nyc', 'New York', 40.7128, -74.006), " \
        "('smk_bos', 'Boston',   42.3601, -71.0589), " \
        "('smk_lax', 'LA',       34.0522, -118.2437)"
      )
      record("spatial.insert", :ok)
    rescue => e
      record("spatial.insert", :error, "#{e.class}: #{e.message[0, 200]}")
      return
    end

    rows = @conn.execute("SELECT id, lat, lon FROM locations WHERE id IN ('smk_nyc','smk_bos','smk_lax')").to_a
    record("spatial.roundtrip",
           (rows.size == 3 && rows.all? { |r| r["lat"].to_f != 0.0 } ? :ok : :fail),
           "rows=#{rows.size}, sample lat=#{rows.first&.dig("lat")}")

    nearest = Location.distance_rows(Location.nearest_sql(lat: 40.7128, lon: -74.006, limit: 1)).first
    record("spatial.nearest", (nearest && nearest["id"] == "smk_nyc" && nearest["dist_m"] < 1.0 ? :ok : :fail),
           "#{nearest&.fetch('id')} #{nearest&.fetch('dist_m')}")
    ids = Location.distance_rows(Location.within_sql(lat: 40.7128, lon: -74.006, meters: 400_000)).map { |r| r["id"] }
    record("spatial.radius", (ids.include?("smk_bos") && !ids.include?("smk_lax") ? :ok : :fail), ids.inspect[0, 80])
  ensure
    # One id per statement: NodeDB rejects a multi-key predicate DELETE.
    %w[smk_nyc smk_bos smk_lax].each { |id| @conn.execute("DELETE FROM locations WHERE id = '#{id}'") rescue nil }
  end

  def section_fts_engine
    puts
    puts "=== Full-text search engine ==="
    Post.where(title: [ "fts_post_a", "fts_post_b" ]).each(&:destroy) rescue nil
    Post.create!(title: "fts_post_a", topic: "smoke_ml", body: "neural networks and deep learning fundamentals")
    Post.create!(title: "fts_post_b", topic: "smoke_rails", body: "ruby on rails active record postgres adapter")
    record("fts.insert", :ok)

    begin
      rows = Post.ranked_search("neural networks")
      scores = rows.map { |r| r["score"].to_f }
      record("fts.ranked", (scores.any? && scores.first.positive? && scores == scores.sort.reverse ? :ok : :fail),
             "rows=#{rows.size} top=#{scores.first}")
      rows = Post.ranked_search("neural networks", topic: "smoke_ml")
      record("fts.topic_filter", (rows.map { |r| r["title"] } == [ "fts_post_a" ] ? :ok : :fail), "rows=#{rows.size}")
      facets = Post.topic_facets
      record("fts.topic_facets", (facets["smoke_ml"] == 1 && facets["smoke_rails"] == 1 ? :ok : :fail), facets.inspect[0, 80])
    rescue => e
      record("fts.ranked", :error, "#{e.class}: #{e.message[0, 200]}")
    end

    begin
      hits = Post.fts_search("neural networks", limit: 5)
      record("fts.search", (hits.any? ? :ok : :fail), "rows=#{hits.length}")
    rescue => e
      record("fts.search", :error, "#{e.class}: #{e.message[0, 200]}")
    end

    begin
      hits = Post.fts_search("nural networks", limit: 5, fuzzy: true)
      record("fts.fuzzy", (hits.any? ? :ok : :fail), "rows=#{hits.length}")
    rescue => e
      record("fts.fuzzy", :error, "#{e.class}: #{e.message[0, 200]}")
    end
  ensure
    # Destroy deletes one id per statement.
    Post.where(title: [ "fts_post_a", "fts_post_b" ]).each(&:destroy) rescue nil
  end

  def section_vector_engine
    puts
    puts "=== Vector engine ==="
    coll = "smoke_vec_#{SecureRandom.hex(3)}"
    begin
      @conn.create_collection(coll)
      @conn.create_vector_index("idx_#{coll}_emb", on: coll, column: :embedding, metric: :cosine, dim: 3)
      @conn.execute(
        "INSERT INTO #{coll} (id, title, embedding) VALUES " \
        "('a1', 'Intro to AI', ARRAY[0.1, 0.2, 0.3]), " \
        "('a2', 'Deep Learning', ARRAY[0.4, 0.5, 0.6])"
      )
      record("vector.insert+index", :ok)
    rescue => e
      record("vector.insert+index", :error, "#{e.class}: #{e.message[0, 200]}")
      return
    end

    begin
      rows = @conn.select_all("SELECT title, COUNT(*) AS n FROM #{coll} GROUP BY title ORDER BY title").to_a
      record("vector.undeclared_field_group", (rows.map { |r| r["title"] } == [ "Deep Learning", "Intro to AI" ] ? :ok : :fail),
             "rows=#{rows.size}")
      rows = @conn.select_all("SELECT id FROM #{coll} WHERE title = 'Deep Learning'").to_a
      record("vector.undeclared_field_filter", (rows.map { |r| r["id"] } == [ "a2" ] ? :ok : :fail), "rows=#{rows.size}")
    rescue => e
      record("vector.undeclared_field_group", :error, "#{e.class}: #{e.message[0, 200]}")
    end

    klass = Class.new(ApplicationRecord) do
      include NodeDB::Vector
      vector_column :embedding, dim: 3
    end
    klass.table_name = coll

    begin
      hits = klass.search_vector(:embedding, [ 0.1, 0.2, 0.3 ], limit: 1)
      ok = hits.is_a?(Array) && hits.first&.key?("distance")
      record("vector.search", (ok ? :ok : :fail), "row=#{hits.first.inspect}")
    rescue => e
      record("vector.search", :error, "#{e.class}: #{e.message[0, 200]}")
    ensure
      @conn.execute("DROP COLLECTION #{coll} PURGE") rescue nil
    end
  end

  # Own temp collection, so the demo data stays untouched. A fulltext index
  # does not cover rows that exist already, so both indexes come before the
  # inserts.
  def section_hybrid_search
    puts
    puts "=== Hybrid search (rrf_score over BM25 + vector) ==="
    coll = "smoke_hyb_#{SecureRandom.hex(3)}"
    begin
      @conn.execute("CREATE COLLECTION #{coll}")
      @conn.execute("CREATE VECTOR INDEX #{coll}_vec ON #{coll} (embedding) METRIC cosine DIM 3")
      @conn.execute("CREATE FULLTEXT INDEX #{coll}_ft ON #{coll} (title)")
      @conn.execute(
        "INSERT INTO #{coll} (id, title, topic, embedding) VALUES " \
        "('h1', 'write ahead logging in databases', 'systems', ARRAY[0.9, 0.1, 0.1]), " \
        "('h2', 'logging frameworks for web apps', 'web', ARRAY[0.1, 0.9, 0.1]), " \
        "('h3', 'storage engines and compaction', 'systems', ARRAY[0.8, 0.2, 0.1]), " \
        "('h4', 'baking sourdough bread', 'food', ARRAY[0.1, 0.1, 0.9])"
      )
    rescue => e
      detail = "setup: #{e.class}: #{e.message[0, 200]}"
      record("hybrid.rrf_fusion", :error, detail)
      record("hybrid.topic_filter", :error, detail)
      return
    end

    fused = lambda do |filter = ""|
      @conn.select_all(
        "SELECT id, title, topic, rrf_score(vector_distance(embedding, ARRAY[0.9, 0.1, 0.1]), " \
        "bm25_score(title, 'write ahead logging'), 60, 60) AS score " \
        "FROM #{coll}#{filter} ORDER BY score DESC LIMIT 5"
      ).map { |row| row["id"] }
    end

    begin
      ids = fused.call
      record("hybrid.rrf_fusion", (ids.first == "h1" && ids.size == 4 ? :ok : :fail), "ids=#{ids.inspect}")
    rescue => e
      record("hybrid.rrf_fusion", :error, "#{e.class}: #{e.message[0, 200]}")
    end

    begin
      ids = fused.call(" WHERE topic = 'systems'")
      record("hybrid.topic_filter", (ids == %w[h1 h3] ? :ok : :fail), "ids=#{ids.inspect}")
    rescue => e
      record("hybrid.topic_filter", :error, "#{e.class}: #{e.message[0, 200]}")
    end
  ensure
    @conn.execute("DROP COLLECTION #{coll} PURGE") rescue nil
  end

  # Own temp collection, so the demo docs stay untouched. SparseDoc builds the
  # literals and runs its ranking query against the temp collection.
  def section_sparse_search
    puts
    puts "=== Sparse search (SPARSEVECTOR + sparse_score) ==="
    coll   = "smoke_sparse_#{SecureRandom.hex(3)}"
    checks = %w[sparse.rank sparse.read_back sparse.reindex]
    begin
      @conn.create_document_strict(coll.to_sym) do |t|
        t.column :id,    "TEXT PRIMARY KEY"
        t.column :title, :text
        t.column :body,  :text
        t.column :terms, "SPARSEVECTOR"
      end
      # s1 = {0: 3.0, 11: 1.0}, s2 = {10: 1.0, 11: 2.0}, s3 = {12: 1.0}.
      { "s1" => "rust rust rust cache", "s2" => "cache cache latency", "s3" => "security" }.each do |id, text|
        @conn.execute("INSERT INTO #{coll} (id, title, body, terms) VALUES (#{@conn.quote(id)}, " \
                      "#{@conn.quote(text)}, '', '#{SparseDoc.literal(SparseDoc.weights(text))}')")
      end
    rescue => e
      detail = "setup: #{e.class}: #{e.message[0, 200]}"
      checks.each { |name| record(name, :error, detail) }
      return
    end

    # Query {0: 1.0, 11: 1.0}: s1 scores 3 + 1, s2 scores 2, s3 shares no dimension.
    query = SparseDoc.weights("rust cache")
    hits  = SparseDoc.search(query, table: coll).map { |hit| [ hit[:id], hit[:score] ] }
    record("sparse.rank", (hits == [ [ "s1", 4.0 ], [ "s2", 2.0 ] ] ? :ok : :fail), hits.inspect)

    stored = @conn.select_value("SELECT terms FROM #{coll} WHERE id = 's1'")
    record("sparse.read_back", (stored == "{0: 3.0, 11: 1.0}" ? :ok : :fail), stored.inspect)

    @conn.execute("UPDATE #{coll} SET terms = '#{SparseDoc.literal({ 11 => 5.0 })}' WHERE id = 's2'")
    @conn.execute("DELETE FROM #{coll} WHERE id = 's1'")
    hits = SparseDoc.search(query, table: coll).map { |hit| [ hit[:id], hit[:score] ] }
    record("sparse.reindex", (hits == [ [ "s2", 5.0 ] ] ? :ok : :fail), hits.inspect)
  ensure
    @conn.execute("DROP COLLECTION #{coll} PURGE") rescue nil
  end

  # Own temp CRDT collection, so the demo notes and their state stay
  # untouched. An anonymous model writes, and CrdtNote reads the state.
  def section_crdt_notes
    puts
    puts "=== CRDT collection (crdt_state) ==="
    coll   = "smoke_crdt_#{SecureRandom.hex(3)}"
    checks = %w[crdt.snapshot crdt.field_update crdt.delete]
    begin
      @conn.create_collection(coll.to_sym, engine_options: { crdt: "true" }) do |t|
        t.column :id,    "TEXT PRIMARY KEY"
        t.column :title, :text
        t.column :body,  :text
      end
      klass = Class.new(ApplicationRecord) { def self.name = "SmokeCrdtNote" }
      klass.table_name  = coll
      klass.primary_key = "id"
      klass.create!(id: "c1", title: "Ridge camp", body: "Tents at the north ridge.")
    rescue => e
      detail = "setup: #{e.class}: #{e.message[0, 200]}"
      checks.each { |name| record(name, :error, detail) }
      return
    end

    state = CrdtNote.state("c1", table: coll)
    record("crdt.snapshot", (state.start_with?("loro") ? :ok : :fail), "bytes=#{state.bytesize}")

    # 400 hex characters appended to the body grow the state by far more
    # than the size noise of a small edit.
    body = "Tents at the north ridge. #{SecureRandom.hex(200)}"
    klass.find("c1").update!(body: body)
    after = CrdtNote.state("c1", table: coll)
    row   = klass.find("c1")
    ok    = row.title == "Ridge camp" && row.body == body && after.bytesize > state.bytesize
    record("crdt.field_update", (ok ? :ok : :fail), "title=#{row.title.inspect} bytes=#{state.bytesize}->#{after.bytesize}")

    klass.where(id: "c1").delete_all
    gone = CrdtNote.state_size("c1", table: coll).nil? && !klass.exists?("c1")
    record("crdt.delete", (gone ? :ok : :fail), "state_size=#{CrdtNote.state_size('c1', table: coll).inspect}")
  ensure
    @conn.execute("DROP COLLECTION #{coll} PURGE") rescue nil
  end

  # Own collections and stream, swapped into the app models, so the demo
  # orders and the positions of the demo stations stay untouched.
  def section_order_feed
    puts
    puts "=== Change stream (consumer groups) ==="
    saved = [ FeedOrder.table_name, FeedReceipt.table_name, FeedStation.stream ]
    tag   = SecureRandom.hex(3)
    FeedOrder.table_name, FeedReceipt.table_name, FeedStation.stream = "smoke_fo_#{tag}", "smoke_fr_#{tag}", "smoke_fe_#{tag}"
    begin
      @conn.create_document_strict(FeedOrder.table_name.to_sym) do |t|
        t.column :id,        "TEXT PRIMARY KEY"
        t.column :customer,  :text
        t.column :total,     :decimal
        t.column :status,    :text
        t.column :placed_at, :datetime
      end
      @conn.create_document_strict(FeedReceipt.table_name.to_sym) do |t|
        t.column :id,         "TEXT PRIMARY KEY"
        t.column :station,    :text
        t.column :order_id,   :text
        t.column :event_type, :text
        t.column :deliveries, :integer
        t.column :handled_at, :datetime
      end
      FeedStation.ensure!
      FeedOrder.place!(3)
      deadline = 5.seconds.from_now
      sleep 0.01 until FeedStation.new("billing").queue.size == 3 || Time.current > deadline
    rescue => e
      detail = "setup: #{e.class}: #{e.message[0, 200]}"
      %w[feed.deliver feed.redeliver feed.replay].each { |name| record(name, :error, detail) }
      return
    end

    kitchen    = FeedStation.new("kitchen")
    deliveries = -> { FeedReceipt.where(station: "kitchen").pluck(:deliveries) }
    sizes = FeedStation.all.map { |station| station.queue.size }
    record("feed.deliver", (sizes == [ 3, 3, 3 ] ? :ok : :fail), "queues=#{sizes.inspect}")

    kitchen.process!(commit: false)
    kitchen.process!
    ok = deliveries.call == [ 2, 2, 2 ] && kitchen.queue.empty?
    record("feed.redeliver", (ok ? :ok : :fail), "deliveries=#{deliveries.call.inspect} queue=#{kitchen.queue.size}")

    kitchen.replay!
    replayed = kitchen.queue.size
    kitchen.process!
    record("feed.replay", (replayed == 3 && deliveries.call == [ 3, 3, 3 ] ? :ok : :fail), "replayed=#{replayed} deliveries=#{deliveries.call.inspect}")
  ensure
    FeedStation.drop! rescue nil
    [ FeedOrder, FeedReceipt ].each { |model| @conn.execute("DROP COLLECTION #{model.table_name} PURGE") rescue nil }
    FeedOrder.table_name, FeedReceipt.table_name, FeedStation.stream = saved
  end
end

ok = FeatureSmoke.new.run
exit(ok ? 0 : 1)
