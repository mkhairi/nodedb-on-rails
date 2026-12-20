# GraphRAG over the article catalog in `embeddings`. One GRAPH RAG FUSION
# statement fuses up to three sources by RRF: the nearest articles by
# vector (the seeds), a walk along their `cites` edges, and BM25 on the
# title. docs/graph.md does not list the BM25 clause. The server source
# and the probes on f57f91b6f and 1cc7e23d5 show it.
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

  # found is false for a node id with no article behind it.
  Hit = Data.define(:id, :title, :topic, :found, :rrf, :vector_rank, :distance, :hop) do
    # The rows carry no text rank. A hit with neither a vector rank nor a
    # hop came from the BM25 leg alone.
    def text_only? = vector_rank.nil? && hop.nil?
  end

  class << self
    # QUERY takes an ARRAY literal only, not a bound parameter. A blank
    # text leaves the BM25 clause out.
    def fusion_sql(vector:, depth:, text: nil)
      depth = Integer(depth)
      raise ArgumentError, "depth must be one of #{DEPTHS.join(', ')}" unless DEPTHS.include?(depth)

      bm25 = text.present? ? "BM25 #{connection.quote(text)} ON 'title' " : ""
      "GRAPH RAG FUSION ON embeddings QUERY ARRAY[#{vector.map { |v| Float(v) }.join(', ')}] " \
        "VECTOR_FIELD 'embedding' VECTOR_TOP_K #{SEEDS} #{bm25}EXPANSION_DEPTH #{depth} " \
        "EDGE_LABEL '#{LABEL}' DIRECTION both FINAL_TOP_K #{FINAL} MAX_VISITED #{MAX_VISITED}"
    end

    # The fused hits in the server's order. A second statement reads the
    # title and topic of each id.
    def search(vector:, depth:, text: nil)
      connection.uncached do
        rows = connection.select_all(fusion_sql(vector:, depth:, text:)).to_a
        ids = rows.map { |row| row["node_id"].to_s }
        docs = ids.empty? ? {} : connection.select_all("SELECT id, title, topic FROM embeddings WHERE id IN (#{quoted(ids)})").index_by { |doc| doc["id"] }
        rows.map { |row| hit(row, docs[row["node_id"].to_s]) }
      end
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

    def hit(row, doc)
      Hit.new(
        id: row["node_id"].to_s, title: doc&.dig("title"), topic: doc&.dig("topic"), found: !doc.nil?,
        rrf: row["rrf_score"].to_f, vector_rank: row["vector_rank"]&.to_i,
        distance: row["vector_distance"]&.to_f, hop: row["hop_distance"]&.to_i
      )
    end
  end
end
