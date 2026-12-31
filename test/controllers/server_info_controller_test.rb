require "test_helper"

class ServerInfoControllerTest < ActionDispatch::IntegrationTest
  setup { skip_if_daemon_down! }

  test "GET /server_info returns 200" do
    get server_info_path
    assert_response :success
    assert_match(/NodeDB server/, response.body)
  end

  # The bar beside each row count is relative to the largest collection. A
  # collection that cannot be counted gets no bar.
  test "GET /server_info draws a bar of rows per collection, scaled to the largest" do
    get server_info_path
    bars = css_select("#collections td meter[aria-hidden=true]")
    assert_operator bars.size, :>, 1
    assert_equal [ bars.map { |bar| bar["value"].to_i }.max.to_s ], bars.map { |bar| bar["max"] }.uniq
    css_select("#collections tbody tr").each do |row|
      count, bar = row.css("td")[4].at_css("code").text, row.at_css("meter") # the Rows column
      count == "?" ? assert_nil(bar) : assert_equal(count, bar["value"])
    end
  end

  # A collection keyed by something other than id still has a count, and so
  # does an array, which takes ARRAY_AGG.
  test "GET /server_info counts the rows of every engine" do
    get server_info_path
    counts = css_select("#collections tbody tr").to_h do |row|
      [ row.at_css("td code").text, row.css("td")[4].at_css("code").text ]
    end
    assert_not_includes counts.values, "?"
    assert_equal KvSession.count.to_s, counts["kv_sessions"]
    assert_equal Metric.count.to_s, counts["metrics"]
    assert_equal ElevationGrid.cell_count.to_s, counts["elevation"]
    assert_match(/\b#{counts.values.sum(&:to_i)} rows across engines/, response.body)
  end

  test "GET /server_info renders all ops SHOW cards" do
    get server_info_path
    assert_response :success
    [ "STATS", "METRICS", "MEMORY", "ROLES", "TENANT 0", "TENANTS", "USERS", "GRAPH STATS" ].each do |cmd|
      assert_match(/SHOW #{cmd}/, response.body, "expected SHOW #{cmd} card")
    end
  end

  test "GET /server_info lists the default tenant and superuser" do
    get server_info_path
    assert_response :success
    assert_match(/superuser/, response.body)
    assert_match(/default/, response.body)
  end

  # A failed call is rescued to an empty list, so the page still renders.
  test "GET /server_info lists the default tenant in the SHOW TENANTS card" do
    get server_info_path
    card = css_select(".card").find { |node| node.at_css("> header h2")&.text == "SHOW TENANTS" }
    assert_includes card.css("tbody td:first-child code").map(&:text), "0"
  end

  test "GET /server_info renders no empty-ops banner on either transport" do
    get server_info_path
    refute_match(/STATS \/ METRICS \/ MEMORY \/ ROLES are empty/, response.body)
  end

  test "GET /server_info reports the NodeDB version against the 0.7.3 floor" do
    get server_info_path
    assert_response :success

    # The card shows the NodeDB version, not the PostgreSQL compatibility
    # level SHOW server_version leads with ("15.0 (NodeDB 0.7.3)").
    assert_match(/NodeDB version/, response.body)
    assert_match(/minimum 0\.7\.3/, response.body)

    version = ActiveRecord::Base.connection.nodedb_version
    if Gem::Version.new(version) >= Gem::Version.new("0.7.3")
      assert_match(/supported/, response.body)
      refute_match(/below 0\.7\.3/, response.body)
    else
      assert_match(/below 0\.7\.3/, response.body)
    end
  end

  test "GET /server_info lists what the adapter compensates for" do
    get server_info_path
    assert_response :success
    assert_match(/Adapter compensations/, response.body)
    assert_match(/ar_advisory_locks/, response.body)
  end

  test "GET /server_info does not run the DDL probe unless asked" do
    get server_info_path
    assert_response :success
    assert_match(/Run DDL probe/, response.body)
    refute_match(/DDL healthy/, response.body)
  end

  test "GET /server_info?ddl_probe=1 round-trips a throwaway collection" do
    get server_info_path(ddl_probe: 1)
    assert_response :success
    assert_match(/DDL healthy/, response.body)

    # The probe cleans up after itself.
    leftovers = ActiveRecord::Base.connection.collections.grep(/\A__ddl_probe_/)
    assert_empty leftovers, "probe left collections behind: #{leftovers.inspect}"
  end

  test "GET /server_info shows the active transport badge" do
    get server_info_path
    # `dd`: the Transport row. The layout also renders a transport badge
    # inside `main` (mobile header), which would match a bare `main .badge`.
    if native?
      assert_select "main dd .badge", text: /native/
    else
      assert_select "main dd .badge", text: /pgwire/
    end
  end

  test "the audit chain runs on request and shows each link, never an entry's detail" do
    get server_info_path
    assert_select "#audit-chain a[href='#{server_info_path(audit_chain: 1, anchor: "audit-chain")}'][data-turbo-prefetch=false]"
    assert_select "#audit-chain table", 0

    tag = "acc_#{SecureRandom.hex(3)}"
    ActiveRecord::Base.connection.execute("CREATE COLLECTION #{tag}")
    ActiveRecord::Base.connection.execute("DROP COLLECTION #{tag}")
    get server_info_path(audit_chain: 1)
    assert_select "#audit-chain[open]"
    assert_select "#audit-chain tbody td", text: /#{tag}/
    assert_select "#audit-chain", text: /VERIFY AUDIT CHAIN\s+VALID/
    assert_select "#audit-chain tbody tr", minimum: 2
    assert_select "#audit-chain tbody tr td", text: "tail", count: 1
    assert_select "#audit-chain tbody tr td", text: "linked", minimum: 1
    assert_select "#audit-chain tbody tr td", text: "broken", count: 0
    assert_no_match(/sql_statement|CREATE /, css_select("#audit-chain").text)
  end
end
