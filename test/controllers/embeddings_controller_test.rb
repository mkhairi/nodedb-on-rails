require "test_helper"

class EmbeddingsControllerTest < ActionDispatch::IntegrationTest
  setup { skip_if_daemon_down! }

  test "GET /embeddings returns 200" do
    get embeddings_path
    assert_response :success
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
    ids.each { |id| Embedding.insert_vector(id: id, title: "title #{id}", topic: topic, vec: [0.1, 0.2, 0.3]) }
    Embedding.insert_vector(id: "emb_#{topic}_none", title: "no topic", vec: [0.1, 0.2, 0.3])

    assert_equal 2, Embedding.topic_counts[topic]
    assert_equal ids, conn.select_all(Embedding.by_topic_sql(topic)).map { |row| row["id"] }

    get embeddings_path, params: { topic: topic }
    assert_response :success
    ids.each { |id| assert_includes response.body, "title #{id}" }
    refute_includes response.body, "no topic"
    assert_includes response.body, CGI.escapeHTML(Embedding.by_topic_sql(topic))
  ensure
    (ids.to_a + ["emb_#{topic}_none"]).each do |id|
      conn.execute("DELETE FROM embeddings WHERE id = #{conn.quote(id)}") rescue nil
    end
  end

  test "POST /embeddings stores the topic" do
    topic = "t_#{SecureRandom.hex(4)}"
    post embeddings_path, params: { title: "posted", topic: topic, embedding: "0.1, 0.2, 0.3" }
    assert_redirected_to embeddings_path
    rows = ActiveRecord::Base.connection.select_all(Embedding.by_topic_sql(topic)).to_a
    assert_equal ["posted"], rows.map { |row| row["title"] }
  ensure
    rows.to_a.each { |row| ActiveRecord::Base.connection.execute("DELETE FROM embeddings WHERE id = '#{row['id']}'") rescue nil }
  end

  test "GET /embeddings/search shows the title stored on each row" do
    conn  = ActiveRecord::Base.connection
    id    = "emb_title_#{SecureRandom.hex(4)}"
    title = "title of #{id}"
    # No seed vector points this way, so this row is the nearest by cosine.
    Embedding.insert_vector(id: id, title: title, vec: [-40.0, -40.0, -40.0])

    # Same direction, other length: cosine distance 0, squared L2 4563.
    get search_embeddings_path, params: { q: "-1, -1, -1" }
    assert_response :success
    assert_includes response.body, title
    assert_match(/cosine distance/, response.body)

    get search_embeddings_path(format: :json), params: { q: "-1, -1, -1" }
    hit = response.parsed_body["results"].find { |r| r["id"] == id }
    assert hit, "search JSON has no row #{id}"
    assert_in_delta 0.0, hit["distance"], 0.001
  ensure
    conn.execute("DELETE FROM embeddings WHERE id = #{conn.quote(id)}") rescue nil
  end

  test "GET /embeddings/search returns 200 (vector index)" do
    get search_embeddings_path, params: { q: "rails" }
    assert_response :success
  end

  test "GET /embeddings.json returns every vector as floats" do
    get embeddings_path(format: :json)
    assert_response :success
    point = response.parsed_body["points"].find { |p| p["id"] == "seed_e01" }
    assert_equal [0.92, 0.08, 0.15], point["vec"]
    assert_equal "systems", point["topic"]
  end

  test "parse_vector reads pgwire text and native arrays" do
    assert_equal [0.92, 0.08, 0.15], Embedding.parse_vector("[0.92,0.08,0.15]")
    assert_equal [0.1, 0.2, 0.3], Embedding.parse_vector("{0.1,0.2,0.3}")
    assert_equal [1.0, 2.0, 3.0], Embedding.parse_vector([1, 2, 3])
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
    assert_select "#vector3d[data-points-url][data-search-url]"
    assert_select "input[data-axis]", count: 3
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
    assert_select "#use-case pre code", minimum: 3
    assert_includes response.body, CGI.escapeHTML(Embedding.hybrid_sql(vector: [0.2, 0.9, 0.2], text: "logging recovery"))
    assert_select "#sidebar a[aria-current=page]", count: 1, text: /Hybrid search/
    refute_select ".alert"
  end

  test "GET /embeddings/hybrid ranks a freshly inserted row on both signals" do
    conn  = ActiveRecord::Base.connection
    id    = "test_hyb_#{SecureRandom.hex(4)}"
    title = "zebrafish logging quorum"
    # The fulltext index exists, so a row inserted now is text-searchable.
    Embedding.insert_vector(id: id, title: title, topic: "systems", vec: [0.9, 0.1, 0.1])

    get hybrid_embeddings_path, params: { q: "zebrafish", vec: "0.9, 0.1, 0.1" }
    assert_response :success
    assert_select "#fused td", text: title
    assert_select "#text-only td", text: title
    assert_select "#vector-only td", text: title
    assert_select "#fused .badge", text: /\Atext #\d+\z/, minimum: 1
  ensure
    conn.execute("DELETE FROM embeddings WHERE id = #{conn.quote(id)}") rescue nil
  end

  test "GET /embeddings/hybrid narrows the fused list to the chosen topic" do
    get hybrid_embeddings_path, params: { topic: "product" }
    assert_response :success
    assert_select "#fused td .badge", text: "product", minimum: 1
    assert_select "#fused td .badge", text: "systems", count: 0
    assert_select "select[name=topic] option[selected]", text: "product"
    assert_includes response.body, CGI.escapeHTML(Embedding.hybrid_sql(vector: [0.2, 0.9, 0.2], text: "logging recovery", topic: "product"))
  end

  test "GET /embeddings/hybrid ignores a topic outside the known topics" do
    get hybrid_embeddings_path, params: { topic: "x' OR '1'='1" }
    assert_response :success
    refute_includes response.body, "WHERE topic"
    refute_select ".alert"
  end

  test "GET /embeddings/hybrid with an unparsable vector shows an error and no results" do
    get hybrid_embeddings_path, params: { vec: "abc" }
    assert_response :success
    assert_select ".alert", text: /Vector needs 3 comma-separated numbers/
    assert_select "#fused tbody tr", count: 1
    assert_select "#fused td .badge", count: 0
  end
end
