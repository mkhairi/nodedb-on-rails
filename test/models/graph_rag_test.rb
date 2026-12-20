require "test_helper"

# GraphRAG over the article catalog. The live tests add run-unique
# articles that point away from every seeded vector, so the seeds never
# enter their results.
class GraphRagTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  def hit(id, text_score: nil) = GraphRag::Hit.new(id:, title: id, topic: nil, rrf: 0.01, vector_rank: nil, distance: nil, hop: nil, text_score:)

  test "text matches go first by BM25, the rest keep the fused order" do
    hits = [ hit("a"), hit("b", text_score: 1.0), hit("c"), hit("d", text_score: 2.5) ]
    assert_equal %w[d b a c], GraphRag.rerank(hits).map(&:id)
    assert_equal %w[a c], GraphRag.rerank([ hit("a"), hit("c") ]).map(&:id)
  end

  test "the fusion statement takes only numbers and a depth of 0 to 2" do
    sql = GraphRag.fusion_sql(vector: [ 0.9, "0.1", 1 ], depth: 1)
    assert_match(/\AGRAPH RAG FUSION ON embeddings QUERY ARRAY\[0\.9, 0\.1, 1\.0\] /, sql)
    assert_match(/EXPANSION_DEPTH 1 EDGE_LABEL 'cites' DIRECTION both .*MAX_VISITED \d+\z/, sql)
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
      @ids = { near: "gr_#{@tag}_near", next: "gr_#{@tag}_next", third: "gr_#{@tag}_third", cited: "gr_#{@tag}_cited" }
      @ghost = "gr_#{@tag}_ghost"
      insert(:near, "Near zq#{@tag}a", [ -0.9, -0.1, -0.1 ])
      insert(:next, "Next zq#{@tag}b", [ -0.85, -0.2, -0.1 ])
      insert(:third, "Third zq#{@tag}c", [ -0.8, -0.3, -0.1 ])
      insert(:cited, "Cited zq#{@tag}d", [ 0.1, 0.1, 0.9 ])
      GraphRag.insert_edge!(@ids[:near], @ids[:cited])
      GraphRag.insert_edge!(@ids[:near], @ghost)
    end

    teardown do
      next unless @ids

      conn = ActiveRecord::Base.connection
      conn.execute("GRAPH DELETE EDGE IN embeddings FROM #{conn.quote(@ids[:near])} TO #{conn.quote(@ghost)} TYPE 'cites'") rescue nil
      conn.execute("DELETE FROM embeddings WHERE id IN (#{@ids.values.map { |id| conn.quote(id) }.join(', ')})")
    end

    test "depth 0 returns the vector seeds alone" do
      ids = GraphRag.search(vector: [ -0.9, -0.1, -0.1 ], text: "", depth: 0).map(&:id)
      assert_equal @ids.values_at(:near, :next, :third).sort, ids.sort
    end

    test "depth 1 adds the cited article and a node with no document" do
      hits = GraphRag.search(vector: [ -0.9, -0.1, -0.1 ], text: "", depth: 1).index_by(&:id)
      assert_equal 0, hits[@ids[:near]].hop
      assert_equal 0, hits[@ids[:near]].vector_rank
      assert_nil hits[@ids[:cited]].vector_rank
      assert_equal 1, hits[@ids[:cited]].hop
      assert_equal "Cited zq#{@tag}d", hits[@ids[:cited]].title
      assert hits.key?(@ghost), hits.keys.inspect
      assert_nil hits[@ghost].title
    end

    test "the text reranks the fused list" do
      hits = GraphRag.search(vector: [ -0.9, -0.1, -0.1 ], text: "zq#{@tag}d", depth: 1)
      assert_equal @ids[:cited], hits.first.id
      assert_operator hits.first.text_score, :>, 0
      assert(hits.drop(1).none?(&:text_score))
    end

    test "the nearest seeded article has hop 0 once the edges are in" do
      GraphRag.ensure_edges!
      top = GraphRag.search(vector: [ 0.9, 0.1, 0.1 ], text: "", depth: 1).min_by { |h| h.vector_rank || Float::INFINITY }
      assert_equal "seed_e02", top.id
      assert_equal 0, top.hop
    end

    def insert(key, title, vec) = Embedding.insert_vector(id: @ids[key], title:, vec:)
  end
end
