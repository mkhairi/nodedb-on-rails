require "test_helper"

class EmbeddingsControllerTest < ActionDispatch::IntegrationTest
  setup { skip_if_daemon_down! }

  # An article of the test, removed at the end.
  def with_article(title: "t_emb_#{SecureRandom.hex(4)}", topic: nil, vec: [ -40.0, -40.0, -40.0 ])
    id = "t_emb_#{SecureRandom.hex(4)}"
    Embedding.create!(id: id, title: title, topic: topic, embedding: vec)
    yield id, title
  ensure
    conn = ActiveRecord::Base.connection
    conn.execute("DELETE FROM embeddings WHERE id = #{conn.quote(id)}") rescue nil
  end

  test "the list shows every article, and an open article lists its nearest neighbours" do
    with_article(topic: "systems") do |id, title|
      get embeddings_path
      assert_split detail: /Use case/
      assert_select row(embedding_path(id)), text: /#{title}.*systems.*-40\.0, -40\.0, -40\.0/m
      assert_select "#list-pane .query-line summary", text: /#{Embedding.points.size} rows/
      titles = css_select("#list-pane > div a span.truncate.text-sm").map(&:text)
      assert_equal titles.sort, titles

      get embedding_path(id)
      assert_split detail: /#{title}/
      assert_select "#{row(embedding_path(id))}[aria-current=page]", 1
      sql = Embedding.nearest_sql([ -40.0, -40.0, -40.0 ], limit: 6)
      assert_select "#detail .query-line code", text: sql
      assert_select "#nearest tbody tr", 6
      # No seed vector points this way, so the article is nearest to itself.
      assert_select "#nearest tbody tr:first-child", text: /#{title} \(this article\)/
      assert_select "#nearest tbody a", 5
    end
  end

  test "a title is data, never markup" do
    with_article(title: "<img src=x onerror=alert(1)>") do |id, _|
      [ embeddings_path, embedding_path(id), search_embeddings_path(q: "-1,-1,-1") ].each do |path|
        get path
        assert_response :success
        assert_select "img[onerror]", 0
      end
    end
  end

  test "an unknown id answers 404 beside the list" do
    get embedding_path("no-such-article", format: :json)
    assert_response :not_found
    get embedding_path("no-such-article")
    assert_response :not_found
    assert_split detail: /no-such-article/
  end

  test "the list opens hybrid search in the pane, and sparse search with its own docs" do
    get embeddings_path
    assert_select "#list-pane > header a[data-turbo-frame=detail][href=?]", hybrid_embeddings_path, text: "Hybrid search"
    assert_select "#list-pane > header a[data-turbo-frame=_top][href=?]", sparse_docs_path(pane: "about"), text: "Sparse search"

    get sparse_docs_path
    assert_select "#list-pane > header a[data-turbo-frame=_top][href=?]", hybrid_embeddings_path, text: "Hybrid search"
    assert_select "#list-pane > header a[data-turbo-frame=detail][aria-current=page]", count: 1, text: "Sparse search"

    [ embeddings_path, hybrid_embeddings_path, sparse_docs_path, new_sparse_doc_path ].each do |path|
      get path
      assert_select "#sidebar a[aria-current=page]", count: 1, text: "Vector search"
      assert_select "#sidebar a[href=?]", hybrid_embeddings_path, 0
      assert_select "#sidebar a[href=?]", sparse_docs_path, 0
    end
  end

  test "GET /embeddings renders the use-case panel and topic counts" do
    get embeddings_path
    assert_response :success
    assert_select "#use-case pre code", minimum: 3
    assert_includes response.body, Embedding::TOPIC_COUNTS_SQL
    assert_select "#by-topic"
  end

  test "topic is an undeclared field that filters and groups" do
    conn  = ActiveRecord::Base.connection
    topic = "t_#{SecureRandom.hex(4)}"
    ids   = %w[a b].map { |k| "emb_#{topic}_#{k}" }
    ids.each { |id| Embedding.create!(id: id, title: "title #{id}", topic: topic, embedding: [ 0.1, 0.2, 0.3 ]) }
    Embedding.create!(id: "emb_#{topic}_none", title: "no topic", embedding: [ 0.1, 0.2, 0.3 ])

    assert_equal 2, Embedding.topic_counts[topic]
    assert_equal ids, conn.select_all(Embedding.by_topic_sql(topic)).map { |row| row["id"] }

    get embeddings_path, params: { topic: topic }
    assert_response :success
    ids.each { |id| assert_includes response.body, "title #{id}" }
    assert_select "#by-topic tbody tr", 2
    assert_includes response.body, CGI.escapeHTML(Embedding.by_topic_sql(topic))
  ensure
    (ids.to_a + [ "emb_#{topic}_none" ]).each do |id|
      conn.execute("DELETE FROM embeddings WHERE id = #{conn.quote(id)}") rescue nil
    end
  end

  test "POST /embeddings stores the topic" do
    topic = "t_#{SecureRandom.hex(4)}"
    post embeddings_path, params: { title: "posted", topic: topic, embedding: "0.1, 0.2, 0.3" }
    rows = ActiveRecord::Base.connection.select_all(Embedding.by_topic_sql(topic)).to_a
    assert_equal [ "posted" ], rows.map { |row| row["title"] }
    assert_redirected_to embedding_path(rows.first["id"])
    follow_redirect!
    assert_split detail: /Article added/
  ensure
    rows.to_a.each { |row| ActiveRecord::Base.connection.execute("DELETE FROM embeddings WHERE id = '#{row['id']}'") rescue nil }
  end

  test "a posted article without a topic is saved with its vector" do
    title = "t_emb_#{SecureRandom.hex(4)}"
    post embeddings_path, params: { title: title, embedding: "0.1, 0.2, 0.3" }
    point = Embedding.points.find { |p| p[:title] == title }
    assert point, "no row titled #{title}"
    assert_equal [ 0.1, 0.2, 0.3 ], point[:vec]
    assert_nil point[:topic]
    assert_redirected_to embedding_path(point[:id])
  ensure
    Embedding.where(id: point[:id]).delete_all if point
  end

  test "the form keeps the list and the typed text on a bad vector" do
    total = Embedding.points.size
    get new_embedding_path
    assert_split detail: /Add an article/
    assert_select "#detail form[data-turbo-frame=_top] input[name=embedding]"
    post embeddings_path, params: { title: "kept title", embedding: "1, 2" }
    assert_response :unprocessable_entity
    assert_split detail: /A vector needs 3 comma-separated numbers/
    assert_select "input[name=title][value='kept title']", 1
    assert_equal total, Embedding.points.size
  end

  test "GET /embeddings/search shows the title stored on each row" do
    conn  = ActiveRecord::Base.connection
    id    = "emb_title_#{SecureRandom.hex(4)}"
    title = "title of #{id}"
    # No seed vector points this way, so this row is the nearest by cosine.
    Embedding.create!(id: id, title: title, embedding: [ -40.0, -40.0, -40.0 ])

    # Same direction, other length: cosine distance 0, squared L2 4563.
    get search_embeddings_path, params: { q: "-1, -1, -1" }
    assert_response :success
    assert_select "#search tbody a[href=?]", embedding_path(id), text: title
    assert_select "#search th", text: "Cosine distance"

    get search_embeddings_path(format: :json), params: { q: "-1, -1, -1" }
    hit = response.parsed_body["results"].find { |r| r["id"] == id }
    assert hit, "search JSON has no row #{id}"
    assert_in_delta 0.0, hit["distance"], 0.001
  ensure
    conn.execute("DELETE FROM embeddings WHERE id = #{conn.quote(id)}") rescue nil
  end

  test "a search without 3 numbers says what it needs" do
    get search_embeddings_path, params: { q: "rails" }
    assert_response :success
    assert_select "#search .alert", text: /A vector needs 3 comma-separated numbers/
    assert_select "#search table", 0
    assert_split detail: /Use case/

    # Float("9" * 400) is Infinity, which no vector holds.
    [ search_embeddings_path(q: "#{"9" * 400},1,1"), hybrid_embeddings_path(vec: "#{"9" * 400},1,1"), graphrag_embeddings_path(vec: "#{"9" * 400},1,1") ].each do |path|
      get path
      assert_response :success
      assert_select "#detail .alert", text: /A vector needs 3 comma-separated numbers/
    end
  end

  test "GET /embeddings.json returns every vector as floats" do
    get embeddings_path(format: :json)
    assert_response :success
    point = response.parsed_body["points"].find { |p| p["id"] == "seed_e01" }
    assert_equal [ 0.92, 0.08, 0.15 ], point["vec"]
    assert_equal "systems", point["topic"]
  end

  test "parse_vector reads pgwire text and native arrays" do
    assert_equal [ 0.92, 0.08, 0.15 ], Embedding.parse_vector("[0.92,0.08,0.15]")
    assert_equal [ 0.1, 0.2, 0.3 ], Embedding.parse_vector("{0.1,0.2,0.3}")
    assert_equal [ 1.0, 2.0, 3.0 ], Embedding.parse_vector([ 1, 2, 3 ])
  end

  test "GET /embeddings/search.json returns the nearest ids" do
    get search_embeddings_path(format: :json), params: { q: "0.9,0.1,0.1" }
    assert_response :success
    ids = response.parsed_body["results"].map { |r| r["id"] }
    assert_includes ids.first(3), "seed_e01"
  end

  test "GET /embeddings renders the 3D vector mount" do
    get embeddings_path
    assert_response :success
    assert_select "#detail [data-controller=vector-space][data-vector-space-points-url-value][data-vector-space-search-url-value] #vector3d", 1
    assert_select "input[data-vector-space-target=axis]", count: 3
  end

  test "GET /embeddings/graphrag fuses vector seeds, citation edges and a BM25 leg in one statement" do
    GraphRag.ensure_edges!
    get embeddings_path
    assert_select "#list-pane > header a[data-turbo-frame=detail][href=?]", graphrag_embeddings_path, text: "GraphRAG"

    get graphrag_embeddings_path
    assert_response :success
    assert_select "form[action='#{graphrag_embeddings_path}'] input[name=q]"
    assert_select "form[action='#{graphrag_embeddings_path}'] input[name=vec]"
    assert_select "form[action='#{graphrag_embeddings_path}'] select[name=depth]"
    assert_split detail: /Articles found by meaning, then by citation/
    assert_select "#graphrag tbody tr", minimum: 4
    assert_select "#graphrag tbody td", text: "hop 1", minimum: 1
    assert_select "#graphrag tbody td", text: "text", minimum: 1
    assert_select "#detail .query-line code", text: GraphRag.fusion_sql(depth: 1, text: "retrieval")
    assert_select "#graphrag pre code", text: /QUERY \$1 .*\$1 = '\[0\.9, 0\.1, 0\.1\]'/m

    get graphrag_embeddings_path, params: { q: "" }
    assert_select "#graphrag tbody td", text: "text", count: 0
    assert_select "#detail .query-line code", text: /BM25/, count: 0

    get graphrag_embeddings_path, params: { depth: "9" }
    assert_select "select[name=depth] option[selected][value='1']"
    get graphrag_embeddings_path, params: { depth: "0" }
    assert_select "#graphrag tbody td", text: "hop 1", count: 0
  end

  test "GET /embeddings/hybrid renders the form, the three rankings and the use-case panel" do
    get hybrid_embeddings_path
    assert_response :success
    assert_select "form[action='#{hybrid_embeddings_path}'] input[name=q]"
    assert_select "form[action='#{hybrid_embeddings_path}'] input[name=vec]"
    assert_select "form[action='#{hybrid_embeddings_path}'] select[name=topic]"
    assert_select "#fused"
    assert_select "#text-only"
    assert_select "#vector-only"
    assert_split detail: /Article search that reads words and meaning/
    assert_select "#hybrid pre code", 2
    assert_select "#detail .query-line code", text: Embedding.hybrid_search("logging recovery", embedding: [ 0.2, 0.9, 0.2 ], limit: 5).to_sql
    assert_select "#list-pane [aria-current=page]", count: 1, text: "Hybrid search"
    assert_select "#detail header[data-open] a[data-split-close=esc][href=?]", embeddings_path, 1
    refute_select ".alert"
  end

  test "GET /embeddings/hybrid ranks a freshly inserted row on both signals" do
    conn  = ActiveRecord::Base.connection
    id    = "test_hyb_#{SecureRandom.hex(4)}"
    title = "zebrafish logging quorum"
    # The fulltext index exists, so a row inserted now is text-searchable.
    Embedding.create!(id: id, title: title, topic: "systems", embedding: [ 0.9, 0.1, 0.1 ])

    get hybrid_embeddings_path, params: { q: "zebrafish", vec: "0.9, 0.1, 0.1" }
    assert_response :success
    assert_select "#fused td a[href=?]", embedding_path(id), text: title
    assert_select "#text-only td", text: title
    assert_select "#vector-only td", text: title
    assert_select "#fused .badge", text: /\Atext #\d+\z/, minimum: 1
    # A bar per score, relative to the first row. A distance gets no bar.
    %w[#fused #text-only].each do |table|
      bars = css_select("#{table} tbody meter[aria-hidden=true]")
      assert_equal css_select("#{table} tbody tr").size, bars.size
      assert_equal bars.first["max"], bars.first["value"]
      assert_operator bars.last["value"].to_f, :<, bars.last["max"].to_f if bars.size > 1
    end
    assert_select "#vector-only meter", 0
  ensure
    conn.execute("DELETE FROM embeddings WHERE id = #{conn.quote(id)}") rescue nil
  end

  test "GET /embeddings/hybrid narrows the fused list to the chosen topic" do
    get hybrid_embeddings_path, params: { topic: "product" }
    assert_response :success
    assert_select "#fused td .badge", text: "product", minimum: 1
    assert_select "#fused td .badge", text: "systems", count: 0
    assert_select "select[name=topic] option[selected]", text: "product"
    assert_select "#detail .query-line code", text: Embedding.where(topic: "product").hybrid_search("logging recovery", embedding: [ 0.2, 0.9, 0.2 ], limit: 5).to_sql
  end

  test "GET /embeddings/hybrid ignores a topic outside the known topics" do
    get hybrid_embeddings_path, params: { topic: "x' OR '1'='1" }
    assert_response :success
    assert_select "#detail .query-line code", text: Embedding.hybrid_search("logging recovery", embedding: [ 0.2, 0.9, 0.2 ], limit: 5).to_sql
    refute_select ".alert"
  end

  test "GET /embeddings/hybrid with an unparsable vector shows an error and no results" do
    get hybrid_embeddings_path, params: { vec: "abc" }
    assert_response :success
    assert_select ".alert", text: /A vector needs 3 comma-separated numbers/
    assert_select "#hybrid-form input[name=vec][value=abc]", 1
    assert_select "#hybrid table", 0
    assert_select "#detail .query-line", 0
  end
end
