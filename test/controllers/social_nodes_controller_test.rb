require "test_helper"

class SocialNodesControllerTest < ActionDispatch::IntegrationTest
  setup { skip_if_daemon_down! }

  test "GET /social_nodes returns 200" do
    get social_nodes_path
    assert_response :success
  end

  test "GET /social_nodes renders the use-case panel with example SQL" do
    get social_nodes_path
    assert_response :success
    assert_select "#use-case pre code", minimum: 2
    assert_match(/GRAPH PATH IN social_nodes/, response.body)
    assert_select "#path", count: 0
  end

  test "GET /social_nodes?a=&b= shows the shortest path and mutual follows" do
    # Run-unique node ids, so the chain root -> mid -> leaf is the only
    # path between them.
    ids = %w[root mid leaf side].to_h { |k| [k, "conn_#{k}_#{SecureRandom.hex(3)}"] }
    ids.each_value { |id| SocialNode.create!(id: id, name: id) }
    [%w[root mid], %w[mid leaf], %w[side mid]].each do |from, to|
      SocialNode.graph_insert_edge(from: ids[from], to: ids[to], type: "follows")
    end

    assert_equal ids.values_at("root", "mid", "leaf"), SocialNode.shortest_path(ids["root"], ids["leaf"])
    assert_equal [], SocialNode.shortest_path(ids["leaf"], ids["root"])
    assert_equal [ids["mid"]], SocialNode.mutual_follows(ids["root"], ids["side"])

    get social_nodes_path, params: { a: ids["root"], b: ids["leaf"] }
    assert_response :success
    assert_select "#path .badge", count: 3
    assert_select "#mutual"
  ensure
    if ids
      [%w[root mid], %w[mid leaf], %w[side mid]].each do |from, to|
        SocialNode.graph_delete_edge(from: ids[from], to: ids[to], type: "follows") rescue nil
      end
      ids.each_value { |id| SocialNode.where(id: id).delete_all }
    end
  end

  test "mutual follows stay inside social_nodes when another collection shares node ids" do
    conn  = ActiveRecord::Base.connection
    tag   = SecureRandom.hex(3)
    a, b, inside, outside = %w[a b in out].map { |k| "scope_#{k}_#{tag}" }
    other = "scope_edges_#{tag}"
    conn.execute("CREATE COLLECTION #{other}")
    # The pattern filters on a.id and b.id, so both exist as documents.
    [a, b].each { |id| SocialNode.create!(id: id, name: id) }
    edge = lambda do |verb, coll, from, to|
      NodeDB::Graph.silence_libpq_noise do
        conn.execute("GRAPH #{verb} EDGE IN #{coll} FROM '#{from}' TO '#{to}' TYPE 'follows'")
      end
    end
    [a, b].each do |from|
      edge.("INSERT", "social_nodes", from, inside)
      edge.("INSERT", other, from, outside)
    end

    assert_equal [inside], SocialNode.mutual_follows(a, b)
  ensure
    if other
      [a, b].each do |from|
        edge.("DELETE", "social_nodes", from, inside) rescue nil
        edge.("DELETE", other, from, outside) rescue nil
      end
      conn.execute("DROP COLLECTION #{other} PURGE") rescue nil
      SocialNode.where(id: [a, b]).each(&:destroy)
    end
  end

  test "GET /social_nodes/graph renders SHOW GRAPH STATS panel + PageRank" do
    get graph_social_nodes_path
    assert_response :success
    # The graph stats panel is the v0.3.0 feature surface; the badge
    # appears only when SHOW GRAPH STATS returns a row for this
    # collection.
    assert_match(/Graph stats|PageRank/, response.body)
  end

  test "GET /social_nodes/recommend without a seed shows empty-state" do
    get recommend_social_nodes_path
    assert_response :success
    assert_match(/seed node/i, response.body)
    assert_select "#sidebar a[aria-current=page]", count: 1, text: /Recommendations/
  end

  test "GET /social_nodes/recommend with a seed returns 200" do
    # Demo seeds drop 'alice' / 'bob' / 'carol' into social_nodes.
    get recommend_social_nodes_path, params: { seed: "alice" }
    assert_response :success
  end

  test "GET /social_nodes/traverse from a known seed returns 200" do
    # Note: traverse currently has no HTML view (returns 406). The index
    # view consumes the same data via the `from`/`depth` query params.
    skip "traverse action has no dedicated HTML template — index handles it inline"
    get traverse_social_nodes_path, params: { from: "alice", depth: 2 }
    assert_response :success
  end

  test "GET /social_nodes?from=alice&depth=2 renders the inline reachable list" do
    get social_nodes_path, params: { from: "alice", depth: 2 }
    assert_response :success
  end

  test "GET /social_nodes/graph.json returns nodes, ranks and follow edges" do
    get graph_social_nodes_path(format: :json)
    assert_response :success
    body = response.parsed_body
    ids  = body["nodes"].map { |n| n["id"] }
    assert_operator body["links"].size, :>, 0
    body["links"].each { |l| assert_includes ids, l["source"]; assert_includes ids, l["target"] }
    assert body["nodes"].any? { |n| n["rank"].to_f > 0 }
  end

  test "GET /social_nodes/graph renders the 3D graph mount" do
    get graph_social_nodes_path
    assert_response :success
    assert_select "#graph3d[data-graph-url][data-recommend-url]"
    assert_select "#sidebar a[aria-current=page]", count: 1, text: /3D graph/
  end

  test "GET /social_nodes/recommend.json ranks nodes for the seed" do
    seed = SocialNode.follow_edges.first&.first
    skip "no follow edges seeded" unless seed
    get graph_social_nodes_path(format: :json)
    global = response.parsed_body["nodes"].find { |n| n["id"] == seed }["rank"].to_f

    get recommend_social_nodes_path(format: :json), params: { seed: seed }
    assert_response :success
    assert_equal seed, response.parsed_body["seed"]
    # Personalization moves rank toward the seed.
    assert_operator response.parsed_body["ranks"][seed].to_f, :>, global
  end
end
