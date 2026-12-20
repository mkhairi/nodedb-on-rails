# GraphRAG over the article catalog in `embeddings`. One GRAPH RAG FUSION
# statement takes the nearest articles by vector as seeds, walks their
# `cites` edges, and fuses the vector rank with the walk by RRF. The
# server has no text step, so a second statement scores the fused ids with
# BM25 on the title, and the text reranks the list.
class GraphRag
  LABEL = "cites".freeze
  SEEDS = 3
  FINAL = 8
  MAX_VISITED = 200
  DEPTHS = [ 0, 1, 2 ].freeze

  # Every seeded article cites another or is cited. A seed with no edge
  # gets no hop_distance and only its vector term in the fused score.
  EDGES = [
    %w[seed_e02 seed_e01], %w[seed_e03 seed_e01], %w[seed_e04 seed_e01],
    %w[seed_e05 seed_e04], %w[seed_e07 seed_e05], %w[seed_e07 seed_e06],
    %w[seed_e07 seed_e10], %w[seed_e08 seed_e09], %w[seed_e10 seed_e09]
  ].freeze

  Hit = Data.define(:id, :title, :topic, :rrf, :vector_rank, :distance, :hop, :text_score)

  class << self
    # QUERY takes an ARRAY literal only, not a bound parameter.
    def fusion_sql(vector:, depth:)
      depth = Integer(depth)
      raise ArgumentError, "depth must be one of #{DEPTHS.join(', ')}" unless DEPTHS.include?(depth)

      "GRAPH RAG FUSION ON embeddings QUERY ARRAY[#{vector.map { |v| Float(v) }.join(', ')}] " \
        "VECTOR_FIELD 'embedding' VECTOR_TOP_K #{SEEDS} EXPANSION_DEPTH #{depth} " \
        "EDGE_LABEL '#{LABEL}' DIRECTION both FINAL_TOP_K #{FINAL} MAX_VISITED #{MAX_VISITED}"
    end

    def text_sql(ids, text)
      words = connection.quote(text)
      "SELECT id, bm25_score(title, #{words}) AS score FROM embeddings " \
        "WHERE text_match(title, #{words}) AND id IN (#{quoted(ids)})"
    end

    # The fused hits, reranked by the text. A node id with no article
    # behind it keeps a nil title.
    def search(vector:, text:, depth:)
      connection.uncached do
        rows = connection.select_all(fusion_sql(vector:, depth:)).to_a
        ids = rows.map { |row| row["node_id"].to_s }
        docs = ids.empty? ? {} : connection.select_all("SELECT id, title, topic FROM embeddings WHERE id IN (#{quoted(ids)})").index_by { |doc| doc["id"] }
        scores = text.blank? || ids.empty? ? {} : connection.select_all(text_sql(ids, text)).to_h { |row| [ row["id"], row["score"].to_f ] }
        rerank(rows.map { |row| hit(row, docs[row["node_id"].to_s], scores[row["node_id"].to_s]) })
      end
    end

    # Text matches go first, by BM25. The rest keep the fused order.
    def rerank(hits)
      hits.each_with_index.sort_by { |h, i| [ h.text_score ? 0 : 1, -(h.text_score || 0), i ] }.map(&:first)
    end

    def insert_edge!(from, to)
      sql = "GRAPH INSERT EDGE IN embeddings FROM #{connection.quote(from)} TO #{connection.quote(to)} TYPE '#{LABEL}' PROPERTIES '{}'"
      NodeDB::Graph.silence_libpq_noise { connection.execute(sql) }
    end

    # A repeated edge collapses into one, so this runs on every seed.
    def ensure_edges! = EDGES.each { |from, to| insert_edge!(from, to) }

    private

    def connection = ActiveRecord::Base.connection
    def quoted(ids) = ids.map { |id| connection.quote(id) }.join(", ")

    def hit(row, doc, text_score)
      Hit.new(
        id: row["node_id"].to_s, title: doc&.dig("title"), topic: doc&.dig("topic"),
        rrf: row["rrf_score"].to_f, vector_rank: row["vector_rank"]&.to_i,
        distance: row["vector_distance"]&.to_f, hop: row["hop_distance"]&.to_i, text_score:
      )
    end
  end
end
