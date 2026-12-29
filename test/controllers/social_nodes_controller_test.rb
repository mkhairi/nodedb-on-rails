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
    ids = %w[root mid leaf side].to_h { |k| [ k, "conn_#{k}_#{SecureRandom.hex(3)}" ] }
    ids.each_value { |id| SocialNode.create!(id: id, name: id) }
    [ %w[root mid], %w[mid leaf], %w[side mid] ].each do |from, to|
      SocialNode.graph_insert_edge(from: ids[from], to: ids[to], type: "follows")
    end

    assert_equal ids.values_at("root", "mid", "leaf"), SocialNode.shortest_path(ids["root"], ids["leaf"])
    assert_equal [], SocialNode.shortest_path(ids["leaf"], ids["root"])
    assert_equal [ ids["mid"] ], SocialNode.mutual_follows(ids["root"], ids["side"])

    get social_nodes_path, params: { a: ids["root"], b: ids["leaf"] }
    assert_response :success
    assert_equal ids.values_at("root", "mid", "leaf").map { |id| social_node_path(id) }, css_select("#path a").map { |a| a["href"] }
    assert_select "#mutual"
  ensure
    if ids
      [ %w[root mid], %w[mid leaf], %w[side mid] ].each do |from, to|
        SocialNode.graph_delete_edge(from: ids[from], to: ids[to], type: "follows") rescue nil
      end
      ids.each_value { |id| SocialNode.where(id: id).delete_all }
    end
  end

  test "the 3D graph lights the shortest path between two people" do
    with_people("ann", "ben", "cat", follows: [ %w[ann ben], %w[ben cat] ]) do |ids|
      get social_nodes_path, params: { a: ids["ann"], b: ids["cat"] }
      assert_select "a#light-path[href=?]", graph_social_nodes_path(a: ids["ann"], b: ids["cat"])

      get graph_social_nodes_path(a: ids["ann"], b: ids["cat"])
      assert_response :success
      graph = css_select("[data-controller=social-graph]").first
      assert_equal ids.values_at("ann", "ben", "cat"), JSON.parse(graph["data-social-graph-path-value"])
      assert_select "#graph3d-path", text: /ann \h+ → ben \h+ → cat \h+, 2 hops/
      assert_select "#graph3d-path a[href=?]", graph_social_nodes_path

      # Follows have a direction: nobody follows back from cat to ann.
      get social_nodes_path, params: { a: ids["cat"], b: ids["ann"] }
      assert_select "a#light-path", 0
      get graph_social_nodes_path(a: ids["cat"], b: ids["ann"])
      assert_equal [], JSON.parse(css_select("[data-controller=social-graph]").first["data-social-graph-path-value"])
      assert_select "#graph3d-path", text: /No path of follows from cat \h+ to ann \h+ within 6 hops/
    end

    [ {}, { a: "alice", b: "alice" } ].each do |people|
      get graph_social_nodes_path(people)
      assert_equal [], JSON.parse(css_select("[data-controller=social-graph]").first["data-social-graph-path-value"])
      assert_select "#graph3d-path", 0
    end
  end

  test "mutual follows stay inside social_nodes when another collection shares node ids" do
    conn  = ActiveRecord::Base.connection
    tag   = SecureRandom.hex(3)
    a, b, inside, outside = %w[a b in out].map { |k| "scope_#{k}_#{tag}" }
    other = "scope_edges_#{tag}"
    conn.execute("CREATE COLLECTION #{other}")
    # The pattern filters on a.id and b.id, so both exist as documents.
    [ a, b ].each { |id| SocialNode.create!(id: id, name: id) }
    edge = lambda do |verb, coll, from, to|
      NodeDB::Graph.silence_libpq_noise do
        conn.execute("GRAPH #{verb} EDGE IN #{coll} FROM '#{from}' TO '#{to}' TYPE 'follows'")
      end
    end
    [ a, b ].each do |from|
      edge.("INSERT", "social_nodes", from, inside)
      edge.("INSERT", other, from, outside)
    end

    assert_equal [ inside ], SocialNode.mutual_follows(a, b)
  ensure
    if other
      [ a, b ].each do |from|
        edge.("DELETE", "social_nodes", from, inside) rescue nil
        edge.("DELETE", other, from, outside) rescue nil
      end
      conn.execute("DROP COLLECTION #{other} PURGE") rescue nil
      SocialNode.where(id: [ a, b ]).each(&:destroy)
    end
  end

  test "the list opens the 3D graph and the recommendations in the detail pane" do
    paths = { "3D graph" => graph_social_nodes_path, "Recommendations" => recommend_social_nodes_path }
    get social_nodes_path
    paths.each { |label, path| assert_select "#list-pane > header a[data-turbo-frame=detail][href=?]", path, text: label }
    assert_select "#list-pane [aria-current]", 0

    paths.each do |label, path|
      get path
      assert_response :success
      assert_select "h1", text: "Social graph", count: 1
      assert_select "#list-pane > div a[data-turbo-frame=detail]", SocialNode.count
      assert_select "#detail header[data-open] a[data-split-close=esc][href=?]", social_nodes_path, 1
      assert_select "#list-pane [aria-current=page]", count: 1, text: label
      assert_select "#sidebar a[aria-current=page]", count: 1, text: "Social Graph"
      assert_select "#sidebar a[href=?]", path, 0
    end
  end

  test "the 3D graph shows the stats, the ranking and its statement" do
    get graph_social_nodes_path
    assert_split detail: /Global PageRank/
    assert_select "#detail [data-controller=social-graph][data-social-graph-graph-url-value][data-social-graph-recommend-url-value] #graph3d", 1
    assert_select "#graph-stats dd", text: SocialNode.graph_stats.first["edge_count"].to_s
    assert_select "#ranks tbody tr", SocialNode.count
    assert_select "#detail .query-line code", text: "GRAPH ALGO PAGERANK ON social_nodes DAMPING 0.85 ITERATIONS 20 TOLERANCE 0.0001"
  end

  test "the recommendations rank everybody but the seed" do
    get recommend_social_nodes_path
    assert_split detail: /No seed yet/
    assert_select "#detail .query-line", 0

    with_people("ann", "ben", "cat", follows: [ %w[ann ben] ]) do |ids|
      get recommend_social_nodes_path, params: { seed: ids["ann"] }
      assert_split detail: /Closest to ann/
      assert_select "#detail select[name=seed] option[selected][value=?]", ids["ann"], 1
      assert_select "#ranks tbody tr", SocialNode.count - 1
      # Ben is the only person ann follows.
      assert_select "#ranks tbody tr:first-child a[href=?]", social_node_path(ids["ben"]), 1
      assert_select "#detail .query-line code", text: /PERSONALIZATION \{"#{ids["ann"]}":1\.0\}\z/
    end
  end

  # The people or the ranking cannot load. The error stands in for the result.
  { all: [ {}, { seed: "alice" } ], graph_algo: [ { seed: "alice" } ] }.each do |query, requests|
    test "GET /social_nodes/recommend shows the error when #{query} raises" do
      SocialNode.define_singleton_method(query) { |*, **| raise ActiveRecord::StatementInvalid, "boom" }
      requests.each do |params|
        get recommend_social_nodes_path, params: params
        assert_response :success
        assert_select "main .alert h2", text: "boom"
        assert_select "main select[name=seed]", 1
        assert_select "#ranks", 0
        assert_select "#detail .query-line", 0
        # The list says that it did not load, and never that nobody is here.
        assert_select "#list-pane", text: /The list did not load/, count: (query == :all ? 1 : 0)
        assert_select "#list-pane", text: /Nobody here yet/, count: 0
      end
    ensure
      SocialNode.singleton_class.send(:remove_method, query)
    end
  end

  test "an unknown seed says that the ranking has no seed" do
    get recommend_social_nodes_path, params: { seed: "nobody-#{SecureRandom.hex(3)}" }
    assert_split detail: /No person has this id/
    get recommend_social_nodes_path, params: { seed: SocialNode.first.id }
    assert_select "#recommendations p", 0
  end

  test "the 3D graph colours by PageRank, or by community with ?color=community" do
    get graph_social_nodes_path
    assert_equal "rank", css_select("[data-controller=social-graph]").first["data-social-graph-mode-value"]
    assert_select "a[aria-current=true]", text: "PageRank"

    with_people("ann", "ben", "cat", follows: [ %w[ann ben], %w[ben cat], %w[cat ann] ]) do |ids|
      get graph_social_nodes_path(color: "community")
      assert_response :success
      graph = css_select("[data-controller=social-graph]").first
      assert_equal "community", graph["data-social-graph-mode-value"]
      assert_select "a[aria-current=true]", text: "Communities"
      groups = SocialNode.communities[:groups]
      assert_select "#communities tbody tr", groups.size
      assert_select "#communities tbody tr", text: /ann #{ids["ann"][/\h+\z/]}.*ben.*cat/
      stat = css_select("#graph-stats dl > div").find { |div| div.at("dt").text == "Components" }
      assert_equal SocialNode.component_count.to_s, stat.at("dd").text
      assert_select "#communities pre code", text: "GRAPH ALGO LOUVAIN ON social_nodes RESOLUTION 0.5"
      assert_select "#communities pre code", text: "GRAPH ALGO WCC ON social_nodes"

      assert_equal graph_social_nodes_path(format: :json, color: "community"), graph["data-social-graph-graph-url-value"]
      get graph_social_nodes_path(format: :json, color: "community")
      nodes = response.parsed_body["nodes"].to_h { |node| [ node["id"], node["community"] ] }
      slot = groups.index(ids.values.sort)
      assert_not_nil slot
      assert_equal [ slot ] * 3, nodes.values_at(*ids.values)
      # Rank mode skips Louvain.
      get graph_social_nodes_path(format: :json)
      assert(response.parsed_body["nodes"].all? { |node| node["community"].nil? })
    end
  end

  test "an unknown colour falls back to PageRank" do
    get graph_social_nodes_path(color: "nope")
    assert_equal "rank", css_select("[data-controller=social-graph]").first["data-social-graph-mode-value"]
    assert_select "#communities", 0
  end

  test "the 3D graph reports an error beside the list" do
    SocialNode.define_singleton_method(:all) { |*| raise ActiveRecord::StatementInvalid, "boom" }
    get graph_social_nodes_path
    assert_split detail: /boom/
    assert_select "#list-pane", text: /The list did not load/
    assert_select "#ranks", 0
    get graph_social_nodes_path(format: :json)
    assert_response :service_unavailable
    assert_equal "boom", response.parsed_body["error"]
  ensure
    SocialNode.singleton_class.send(:remove_method, :all)
  end

  # Run-unique people, removed with their edges.
  def with_people(*names, follows: [])
    tag = SecureRandom.hex(3)
    ids = names.to_h { |name| [ name, "p_#{name}_#{tag}" ] }
    ids.each { |name, id| SocialNode.create!(id: id, name: "#{name} #{tag}") }
    follows.each { |from, to| SocialNode.graph_insert_edge(from: ids[from], to: ids[to], type: "follows") }
    yield ids
  ensure
    ids&.values&.permutation(2) { |from, to| SocialNode.graph_delete_edge(from: from, to: to, type: "follows") rescue nil }
    SocialNode.where(id: ids.values).delete_all if ids
  end

  test "GET /social_nodes shows the list beside the use case" do
    with_people("ann") do |ids|
      get social_nodes_path
      assert_split detail: /Use case/
      assert_select row(social_node_path(ids["ann"])), text: /#{ids["ann"]}/
    end
  end

  test "a person shows who they follow, who follows them, and who they reach" do
    with_people("ann", "ben", "cat", "dan", follows: [ %w[ann ben], %w[ben cat], %w[dan ann] ]) do |ids|
      get social_node_path(ids["ann"]), params: { depth: 2 }
      assert_response :success
      assert_split detail: /ann/
      assert_select "#{row(social_node_path(ids["ann"]))}[aria-current=page]", 1
      people = ->(section) { css_select("##{section} a").map { |a| a["href"] }.sort }
      assert_equal [ social_node_path(ids["ben"]) ], people.("follows")
      assert_equal [ social_node_path(ids["dan"]) ], people.("followers")
      assert_equal ids.values_at("ben", "cat").map { |id| social_node_path(id) }.sort, people.("reachable")
      assert_select "#detail .query-line code", text: SocialNode.traverse_sql(ids["ann"], depth: 2)
      assert_select "#detail .query-line summary", text: /2 rows/

      get social_node_path(ids["ann"]), params: { depth: 1 }
      assert_equal [ social_node_path(ids["ben"]) ], people.("reachable")
      get social_node_path(ids["ann"]), params: { depth: 999 }
      assert_select "input[name=depth][value='6']"
    end
  end

  test "a person can follow somebody new, and nobody can follow themselves" do
    with_people("ann", "ben") do |ids|
      get social_node_path(ids["ann"])
      assert_select "#follows", text: /Follows nobody yet/
      assert_select "#reachable", text: /Nobody within 2 hops/
      assert_select "#follow[data-turbo-frame=_top] option[value='#{ids["ben"]}']", 1
      assert_select "#follow option[value='#{ids["ann"]}']", 0

      post edge_social_nodes_path, params: { from: ids["ann"], to: ids["ben"] }
      assert_redirected_to social_node_path(ids["ann"])
      assert_equal [ ids["ben"] ], SocialNode.graph_traverse(from: ids["ann"], depth: 1, direction: :out)
      follow_redirect!
      assert_select "#follow option[value='#{ids["ben"]}']", 0

      [ ids["ann"], "", "no-such-person" ].each do |to|
        post edge_social_nodes_path, params: { from: ids["ann"], to: to }
        assert_redirected_to social_node_path(ids["ann"])
        assert_match(/Pick another person/, flash[:alert])
      end
      assert_equal [ ids["ben"] ], SocialNode.graph_traverse(from: ids["ann"], depth: 1, direction: :out)
    end
  end

  test "the same person twice is no question for the graph" do
    get social_nodes_path, params: { a: "alice", b: "alice" }
    assert_response :success
    assert_select "#detail", text: /Pick two different people/
    assert_select "#path", 0
  end

  test "a parameter that is not a string is no server error" do
    get social_nodes_path, params: { a: [ "x" ], b: [ "y" ] }
    assert_response :success
    get social_node_path(SocialNode.first), params: { depth: [ "1" ] }
    assert_response :success
  end

  test "the connect form keeps the use case open on a small screen" do
    get social_nodes_path, params: { pane: "about" }
    assert_select "#connections input[type=hidden][name=pane][value=about]", 1
    get social_nodes_path
    assert_select "#connections input[name=pane]", 0
  end

  test "an unknown id answers 404 beside the list" do
    [ -> { get social_node_path("no-such-person") }, -> { delete social_node_path("no-such-person") } ].each do |request|
      request.call
      assert_response :not_found
      assert_split detail: /no-such-person/
    end
  end

  test "create keeps the list on an error and opens the new person" do
    id = "p.new_#{SecureRandom.hex(3)}" # a dot is part of the id, not a format
    get new_social_node_path
    assert_split detail: /Add a person/
    post social_nodes_path, params: { social_node: { id: "", name: "x" } }
    assert_response :unprocessable_entity
    assert_split detail: /Id is required/
    post social_nodes_path, params: { social_node: { id: id, name: "x" } }
    assert_redirected_to social_node_path(id)
    follow_redirect!
    assert_select "#{row(social_node_path(id))}[aria-current=page]", 1
    delete social_node_path(id)
    assert_redirected_to social_nodes_path
    assert_nil SocialNode.find_by(id: id)
  ensure
    SocialNode.find_by(id: id)&.destroy
  end

  test "an id that has no URL of its own is refused" do
    slash = "t#{SecureRandom.hex(3)}/b"
    refused = { slash => /cannot hold a slash/ }.merge(%w[new graph recommend . ..].index_with(/is a reserved word/))
    refused.each do |id, message|
      post social_nodes_path, params: { social_node: { id: id, name: "x" } }
      assert_response :unprocessable_entity, id
      assert_split detail: /Add a person/
      assert_match message, response.body, id
      assert_nil SocialNode.find_by(id: id), id
    end
    get social_nodes_path
    assert_response :success
  ensure
    # delete_all needs no URL, so it removes a row the old code saved.
    SocialNode.where(id: refused.keys).delete_all if refused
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

  test "GET /social_nodes/recommend.json ranks nodes for the seed" do
    seed = SocialNode.follow_edges.first&.first
    assert seed, "no follow edges: run bin/rails runner db/seeds.rb"
    get graph_social_nodes_path(format: :json)
    global = response.parsed_body["nodes"].find { |n| n["id"] == seed }["rank"].to_f

    get recommend_social_nodes_path(format: :json), params: { seed: seed }
    assert_response :success
    assert_equal seed, response.parsed_body["seed"]
    # Personalization moves rank toward the seed.
    assert_operator response.parsed_body["ranks"][seed].to_f, :>, global
  end
end
