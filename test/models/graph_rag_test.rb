require "test_helper"

# GraphRAG over the article catalog. The live tests query a negative
# direction, where only their run-unique seeds sit.
class GraphRagTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  test "the fusion statement takes only numbers and a depth of 0 to 2, and drops BM25 without text" do
    sql = GraphRag.fusion_sql(vector: [ 0.9, "0.1", 1 ], depth: 1)
    assert_match(/\AGRAPH RAG FUSION ON embeddings QUERY ARRAY\[0\.9, 0\.1, 1\.0\] /, sql)
    assert_match(/EXPANSION_DEPTH 1 EDGE_LABEL 'cites' DIRECTION both .*MAX_VISITED \d+\z/, sql)
    assert_no_match(/BM25/, sql)
    assert_no_match(/BM25/, GraphRag.fusion_sql(vector: [ 0.9, 0.1, 0.1 ], depth: 1, text: " "))
    assert_raises(ArgumentError) { GraphRag.fusion_sql(vector: [ 0.9, 0.1, 0.1 ], depth: 3) }
    assert_raises(ArgumentError) { GraphRag.fusion_sql(vector: [ "0.9); DROP", 0.1, 0.1 ], depth: 1) }
  end

  test "every seeded article has a citation edge" do
    assert_equal Embedding::SAMPLES.map { |s| s[:id] }.sort, GraphRag::EDGES.flatten.uniq.sort
  end

  class Live < ActiveSupport::TestCase
    self.use_transactional_tests = false

    setup do
      skip_if_daemon_down!
      @tag = SecureRandom.hex(3)
      @ids = %i[near next third cited lonely].index_with { |key| "gr_#{@tag}_#{key}" }
      @ghost = "gr_#{@tag}_ghost"
      insert(:near, "Near zq#{@tag}a", [ -0.9, -0.1, -0.1 ])
      insert(:next, "Next zq#{@tag}b", [ -0.85, -0.2, -0.1 ])
      insert(:third, "Third zq#{@tag}c", [ -0.8, -0.3, -0.1 ])
      insert(:cited, "Cited zq#{@tag}d", [ 0.1, 0.1, 0.9 ])
      insert(:lonely, "Lonely zq#{@tag}e", [ 0.1, 0.9, 0.1 ])
      GraphRag.insert_edge!(@ids[:near], @ids[:cited])
      GraphRag.insert_edge!(@ids[:near], @ghost)
    end

    teardown do
      next unless @ids

      conn = ActiveRecord::Base.connection
      delete_ghost = "GRAPH DELETE EDGE IN embeddings FROM #{conn.quote(@ids[:near])} TO #{conn.quote(@ghost)} TYPE 'cites'"
      NodeDB::Graph.silence_libpq_noise { conn.execute(delete_ghost) } rescue nil
      conn.execute("DELETE FROM embeddings WHERE id IN (#{@ids.values.map { |id| conn.quote(id) }.join(', ')})")
    end

    test "depth 0 returns the vector seeds alone" do
      ids = GraphRag.search(vector: [ -0.9, -0.1, -0.1 ], depth: 0).map(&:id)
      assert_equal @ids.values_at(:near, :next, :third).sort, ids.sort
    end

    test "depth 1 adds the cited article and a node with no article" do
      hits = GraphRag.search(vector: [ -0.9, -0.1, -0.1 ], depth: 1).index_by(&:id)
      assert_equal 0, hits[@ids[:near]].hop
      assert_equal 0, hits[@ids[:near]].vector_rank
      # A seed with no edge gets no hop distance.
      assert_nil hits[@ids[:next]].hop
      assert_not hits[@ids[:next]].text_only?
      assert_not hits[@ids[:cited]].text_only?
      assert_nil hits[@ids[:cited]].vector_rank
      assert_equal 1, hits[@ids[:cited]].hop
      assert_equal "Cited zq#{@tag}d", hits[@ids[:cited]].title
      assert hits.key?(@ghost), hits.keys.inspect
      assert_not hits[@ghost].found
      assert_nil hits[@ghost].title
    end

    test "the BM25 leg adds an article that neither the vector nor the walk reaches" do
      without = GraphRag.search(vector: [ -0.9, -0.1, -0.1 ], depth: 1).map(&:id)
      assert_not_includes without, @ids[:lonely]

      hit = GraphRag.search(vector: [ -0.9, -0.1, -0.1 ], depth: 1, text: "zq#{@tag}e").find { |h| h.id == @ids[:lonely] }
      assert hit, "the text match is in the fused list"
      assert hit.text_only?
      assert hit.found

      plain = GraphRag.search(vector: [ -0.9, -0.1, -0.1 ], depth: 1).find { |h| h.id == @ids[:cited] }
      cited = GraphRag.search(vector: [ -0.9, -0.1, -0.1 ], depth: 1, text: "zq#{@tag}d").find { |h| h.id == @ids[:cited] }
      assert_not cited.text_only?, "a text match on a walked article keeps its hop"
      assert_operator cited.rrf, :>, plain.rrf
    end

    test "the BM25 text is quoted" do
      assert_includes GraphRag.fusion_sql(vector: [ 0.9, 0.1, 0.1 ], depth: 1, text: "it's"), "BM25 'it''s' ON 'title' "
    end

    test "a seeded article has hop 0 once the edges are in" do
      GraphRag.ensure_edges!
      top = GraphRag.search(vector: [ 0.9, 0.1, 0.1 ], depth: 1).find { |h| h.id == "seed_e02" }
      assert_equal 0, top&.hop
    end

    def insert(key, title, vec) = Embedding.insert_vector(id: @ids[key], title:, vec:)
  end
end
