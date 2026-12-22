require "test_helper"

# Intro + docs are static: they must render with or without a live
# daemon (no skip_if_daemon_down!).
class PagesControllerTest < ActionDispatch::IntegrationTest
  test "GET / renders the intro with engine cards" do
    get root_path
    assert_response :success
    assert_match(/NodeDB on Rails/, response.body)
    # one card per engine demo
    %w[Articles Timeseries Array Sparse CRDT Tenants].each { |label| assert_match(label, response.body) }
    assert_match(/disposable data only/i, response.body)
    # the row-level-security card carries its feature badge
    assert_select ".demo-card", text: /Row-level security/
    assert_select ".demo-card [data-feature]", text: "row-level security"
    # the schema-graduation card carries its feature badges
    assert_select ".demo-card", text: /Schema graduation/
    assert_select ".demo-card [data-feature]", text: "convert collection"
    # the valid-time card carries its feature badge
    assert_select ".demo-card", text: /Valid time/
    assert_select ".demo-card [data-feature]", text: "valid time"
    # the continuous-aggregate card carries its feature badge
    assert_select ".demo-card", text: /Continuous aggregate/
    assert_select ".demo-card [data-feature]", text: "continuous aggregate"
    # the procedures card carries its feature badges
    assert_select ".demo-card", text: /Procedures & triggers/
    assert_select ".demo-card [data-feature]", text: "trigger"
    assert_select ".demo-card [data-feature]", text: "procedure"
    # the spatial heat map card carries the spatial engine badge
    assert_select ".demo-card", text: /Spatial heat map/ do
      assert_select "[data-engine]", text: "spatial"
      assert_select "[data-feature]", text: "H3"
    end

    # Layout: Docs pinned in the sidebar Help group, runtime versions in
    # the page footer.
    assert_match(/id="group-label-help"/, response.body)
    assert_match(%r{href="#{docs_path}"}, response.body)
    assert_match(/Rails #{Regexp.escape(Rails.version)}/, response.body)
    assert_match(/Ruby #{Regexp.escape(RUBY_VERSION)}/, response.body)
  end

  test "home and docs have the top bar of the other pages" do
    { root_path => "NodeDB on Rails", docs_path => "Docs", metrics_path => "Timeseries" }.each do |path, title|
      get path
      assert_response :success
      assert_select "main header h1", text: title, count: 1
      assert_select "h1", count: 1
      assert_select "main header button[aria-controls=sidebar][data-action='sidebar#toggle']", count: 1
    end
  end

  test "every sidebar link keeps its name and an icon for the collapsed sidebar" do
    get root_path
    assert_select "#sidebar nav a" do |links|
      links.each do |link|
        assert_equal 1, link.css("> i.ti").size
        assert_predicate link.at_css("> span").text, :present?
      end
    end
    assert_match(/classList\.toggle\("sidebar-mini"/, response.body)
  end

  test "GET / shows the active transport badge in the sidebar footer" do
    get root_path
    assert_response :success
    assert_select "#sidebar footer .badge", text: (native? ? "native" : "pgwire")
  end

  test "GET / renders the dark mode toggle and the theme script" do
    get root_path
    assert_response :success
    assert_select "button[aria-label='Toggle dark mode']", minimum: 1
    assert_match(/nodedb-theme/, response.body)
  end

  test "GET / badge matches daemon reachability on a pool with no live connection" do
    ActiveRecord::Base.connection_pool.disconnect!
    get root_path
    assert_response :success
    up = native? ? nodedb_native_up? : nodedb_pgwire_up?
    assert_match(up ? /daemon connected/ : /daemon unreachable/, response.body)
  end

  test "GET / still renders, reading unreachable, when the connection raises" do
    pool = ActiveRecord::Base.connection_pool
    pool.define_singleton_method(:with_connection) { |*| raise ActiveRecord::ConnectionNotEstablished, "down" }
    get root_path
    assert_response :success
    assert_match(/daemon unreachable/, response.body)
  ensure
    pool.singleton_class.remove_method(:with_connection) if pool
  end

  test "GET / hero shows the live server and the app" do
    skip_if_daemon_down!
    get root_path
    assert_response :success
    cfg = ActiveRecord::Base.connection_db_config.configuration_hash
    internal = ServerInfoController::INTERNAL_COLLECTIONS
    collections = ActiveRecord::Base.connection.execute("SHOW COLLECTIONS").to_a.count { |row| !internal.include?(row["name"]) }
    assert_select "#hero" do
      assert_select "h2", count: 1
      assert_select "[data-fact=server]", text: /online/
      assert_select "[data-fact=nodedb]", text: /\A\d+\.\d+\.\d+\z/
      assert_select "[data-fact=transport]", text: native? ? "native" : "pgwire"
      assert_select "[data-fact=endpoint]", text: "#{[ cfg[:host], cfg[:port] ].compact.join(":")}/#{cfg[:database]}"
      assert_select "[data-fact=round-trip]", text: /\A\d+(\.\d)? ms\z/
      assert_select "[data-fact=memory]", text: /\A[\d.]+ (Bytes?|[KMGT]B) of [\d.]+ [KMGT]B\z/
      assert_select "[data-fact=collections]", text: collections.to_s
      assert_select "[data-fact=rows]", text: /\A[\d,]+\z/
      assert_select "[data-fact=rails]", text: Rails.version
      assert_select "[data-fact=ruby]", text: RUBY_VERSION
      assert_select "[data-fact=adapter]", text: Gem.loaded_specs["activerecord-nodedb-adapter"].version.to_s
    end
    assert_select "main .sticky .badge", text: /NodeDB \d+\.\d+\.\d+/
    # The hero holds the versions, so the old Stack card goes.
    assert_select ".card header h2", text: "Stack", count: 0
  end

  test "GET / hero keeps the app facts and drops the server numbers when the daemon is down" do
    pool = ActiveRecord::Base.connection_pool
    pool.define_singleton_method(:with_connection) { |*| raise ActiveRecord::ConnectionNotEstablished, "down" }
    get root_path
    assert_response :success
    assert_select "#hero [data-fact=server]", text: /unreachable/
    assert_select "#hero [data-fact=rails]", text: Rails.version
    assert_select "#hero [data-fact=endpoint]", count: 1
    # The app counts its demo pages. NodeDB's own engine count differs.
    assert_select "#hero [data-fact=demos]", text: PagesController::ENGINE_COUNTS.size.to_s
    %w[nodedb round-trip memory collections rows].each { |fact| assert_select "#hero [data-fact=#{fact}]", count: 0 }
  ensure
    pool.singleton_class.remove_method(:with_connection) if pool
  end

  test "GET / hero drops one fact when its probe raises and keeps the rest" do
    skip_if_daemon_down!
    with_show_memory(-> { raise ActiveRecord::StatementInvalid, "stricter build" }) { get root_path }
    assert_response :success
    assert_select "#hero [data-fact=memory]", count: 0
    %w[nodedb round-trip collections].each { |fact| assert_select "#hero [data-fact=#{fact}]", count: 1 }
  end

  test "GET / hero drops the memory row when SHOW MEMORY reports no budget" do
    skip_if_daemon_down!
    with_show_memory(-> { [] }) { get root_path }
    assert_response :success
    assert_select "#hero [data-fact=memory]", count: 0
  end

  test "GET / names the NodeDB engines behind each demo card" do
    get root_path
    assert_response :success
    {
      articles_path         => %w[document_strict],
      posts_path            => %w[document_strict fts],
      locations_path        => %w[document_strict spatial],
      social_nodes_path     => %w[document_schemaless graph],
      metrics_path          => %w[timeseries],
      page_views_path       => %w[columnar],
      elevation_grids_path  => %w[array],
      embeddings_path       => %w[document_schemaless vector fts],
      sparse_docs_path      => %w[document_strict sparse],
      crdt_notes_path       => %w[document_schemaless crdt],
      kv_sessions_path      => %w[kv],
      order_feed_path       => %w[document_strict],
      audit_logs_path       => %w[document_strict],
      tenants_path          => %w[document_strict],
      server_info_path      => []
    }.each do |path, engines|
      card = css_select("main a.card[href='#{path}']")
      assert_equal 1, card.size, path
      assert_equal engines, card.first.css("[data-engine]").map(&:text), path
    end
  end

  test "GET / names the server features a demo card shows" do
    get root_path
    {
      articles_path    => [ "schema evolution", "live select" ],
      order_feed_path  => [ "change stream" ],
      kv_sessions_path => [ "ttl", "rate limit", "protocols" ],
      audit_logs_path  => [ "bitemporal" ],
      tenants_path     => [ "multi-tenancy" ],
      social_nodes_path => [ "graph algorithms" ],
      topics_path      => [ "topic", "cron" ],
      server_info_path => [ "audit chain" ],
      embeddings_path  => [ "graphrag" ],
      metrics_path     => []
    }.each do |path, features|
      card = css_select("main a.card[href='#{path}']").first
      assert_equal features, card.css("[data-feature]").map(&:text), path
      # A feature badge is no engine badge.
      assert_empty card.css("[data-engine]").map(&:text) & features, path
    end
  end

  test "GET /docs renders every section anchor" do
    get docs_path
    assert_response :success
    %w[setup transports documents fts spatial graph timeseries columnar array vector hybrid graphrag sparse crdt feed kv
       bitemporal tenants adapter operating-notes].each do |anchor|
      assert_match(/id="#{anchor}"/, response.body)
    end
  end

  test "GET / still renders when one engine count raises" do
    Article.define_singleton_method(:count) { |*| raise ActiveRecord::StatementInvalid, "boom" }
    get root_path
    assert_response :success
  ensure
    Article.singleton_class.send(:remove_method, :count)
  end

  test "GET / shows row counts and the daemon version when the daemon is up" do
    up = native? ? nodedb_native_up? : nodedb_pgwire_up?
    return unless up

    get root_path
    assert_response :success
    assert_select ".card .badge", text: /\d rows/
    assert_match(/NodeDB \d+\.\d+/, response.body)
  end

  test "every Tabler icon used in views exists in tabler-icons.min.css" do
    defined = Rails.root.join("vendor/stylesheets/tabler-icons.min.css").read.scan(/\.(ti-[a-z0-9-]+):before/).flatten.to_set
    used = Dir.glob(Rails.root.join("app/views/**/*.erb")).flat_map { |f| File.read(f).scan(/\b(ti-[a-z0-9-]+)\b/).flatten }.uniq
    assert_empty used - defined.to_a, "Missing Tabler icon classes in views"
  end

  private

  # Swaps the adapter's show_memory for the block's duration.
  def with_show_memory(body)
    adapter = ActiveRecord::Base.connection.class
    adapter.alias_method :show_memory_before_stub, :show_memory
    adapter.define_method(:show_memory, &body)
    yield
  ensure
    if adapter&.method_defined?(:show_memory_before_stub)
      adapter.alias_method :show_memory, :show_memory_before_stub
      adapter.remove_method :show_memory_before_stub
    end
  end
end
