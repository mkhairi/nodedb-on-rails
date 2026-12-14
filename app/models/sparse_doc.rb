# Support articles with a sparse keyword vector, on a document_strict
# collection with a SPARSEVECTOR column. A fixed vocabulary maps a word to an
# integer dimension. `terms` holds the count of each vocabulary word in the
# title and body, so a doc stores only the dimensions it uses.
#
# Writes are plain ActiveRecord: `terms` goes in as a literal such as
# `{3: 1.0, 7: 2.0}`, and SELECT reads it back as the same text. Only
# vocabulary dimensions and Ruby-formatted floats reach a sparse literal.
#
# Ranking quirk on NodeDB build 05905cb68: a top-level SELECT that selects
# `sparse_score(...)` as a column and orders by it returns zero rows here.
# Probes saw rows only on a table of `id` and `terms` alone where every row
# matches the query. A third column such as `title`, or one row that shares
# no dimension with the query, gives zero rows. A top-level SELECT of ids
# only works but carries no score. The same ORDER BY
# inside a subquery works, and the outer row carries the dot product in
# `distance`. The score arrives as a String on pgwire and a Float on native,
# so `search` casts it with `to_f` and sorts the rows by score.
class SparseDoc < ApplicationRecord
  self.table_name  = "sparse_docs"
  self.primary_key = "id"

  # Word => dimension. A word outside this list carries no weight.
  VOCABULARY = %w[
    rust go database index vector graph query storage replication
    backup latency cache security search timeseries sync cluster schema
  ].each_with_index.to_h.freeze
  WORDS = VOCABULARY.invert.freeze

  SEARCH_LIMIT = 5
  TITLE_MAX    = 120
  BODY_MAX     = 2_000
  QUERY_MAX    = 200

  LIST_SQL = "SELECT * FROM sparse_docs".freeze

  validates :title, presence: true, length: { maximum: TITLE_MAX }
  validates :body, length: { maximum: BODY_MAX }

  before_validation { self.terms = self.class.literal(self.class.weights("#{title} #{body}")) }

  # Ten deterministic support articles. Ids start with sp_. Tests use t_sp_.
  SAMPLES = [
    { id: "sp_01", title: "Rust client quickstart",
      body: "Connect from Rust with the async client. The Rust driver pools connections and retries a query on a dropped socket." },
    { id: "sp_02", title: "Go client quickstart",
      body: "Connect from Go with the database/sql driver. Each Go query runs on a pooled connection." },
    { id: "sp_03", title: "Choosing an index",
      body: "A secondary index speeds up a query that filters on one field. A vector index serves nearest-neighbour search, and a fulltext index serves keyword search." },
    { id: "sp_04", title: "Vector search tuning",
      body: "Vector search trades recall for latency. Raise the candidate count for recall and keep the vector index in cache for latency." },
    { id: "sp_05", title: "Graph traversal basics",
      body: "A graph query follows edges from a start node. Limit the depth of a graph traversal to keep latency low." },
    { id: "sp_06", title: "Replication and failover",
      body: "Replication copies each write to the replicas in the cluster. When the leader fails, the cluster promotes a replica and replication resumes." },
    { id: "sp_07", title: "Backup and restore",
      body: "Take a backup from a replica to keep load off the leader. Restore a backup into a fresh storage directory, then check the schema." },
    { id: "sp_08", title: "Cache sizing for low latency",
      body: "The block cache holds hot storage pages. A cache that is too small raises read latency, and a large cache uses memory the query planner needs." },
    { id: "sp_09", title: "Security checklist",
      body: "Rotate credentials, enable TLS on every listener, and grant each user the least privilege. Audit security settings after each upgrade." },
    { id: "sp_10", title: "Timeseries retention and sync",
      body: "A timeseries collection drops old rows with a retention policy. Edge devices sync timeseries rows to the cluster when they reconnect." }
  ].freeze

  class << self
    # Lowercase words of the text, in order.
    def tokens(text)
      text.to_s.downcase.scan(/[[:alnum:]]+/)
    end

    # { dimension => count } over the vocabulary words of the text.
    def weights(text)
      tokens(text).each_with_object(Hash.new(0.0)) do |word, acc|
        dim = VOCABULARY[word]
        acc[dim] += 1.0 if dim
      end
    end

    # The query words split into a weight map and the unknown words. Each
    # occurrence of a known word adds 1.0. The query is capped at QUERY_MAX
    # characters.
    def parse_query(query)
      words = tokens(query.to_s[0, QUERY_MAX])
      { weights: weights(words.join(" ")), ignored: words.reject { |word| VOCABULARY.key?(word) }.uniq }
    end

    # A sparse literal such as `{3: 1.0, 7: 2.0}`, lowest dimension first.
    # Integer() and Float() raise on anything else, so no text reaches it.
    def literal(weights)
      "{#{weights.sort.map { |dim, weight| "#{Integer(dim)}: #{Float(weight)}" }.join(', ')}}"
    end

    # { dimension => weight } read back from a stored literal.
    def parse_literal(text)
      text.to_s.scan(/(\d+):\s*([-+.\deE]+)/).to_h { |dim, weight| [dim.to_i, weight.to_f] }
    end

    # The vocabulary words of a weight map, as "word x weight".
    def term_labels(weights)
      weights.sort.map { |dim, weight| "#{WORDS.fetch(dim, dim)} x #{weight.to_i == weight ? weight.to_i : weight}" }
    end

    # The ranking runs as a subquery. See the quirk in the class comment.
    # The query vector goes through `literal`, so only numbers reach the SQL.
    def search_sql(weights, table: table_name, limit: SEARCH_LIMIT)
      "SELECT s.id, s.title, s.distance FROM (SELECT * FROM #{collection_name(table)} " \
      "ORDER BY sparse_score(terms, '#{literal(weights)}') LIMIT #{Integer(limit)}) s"
    end

    # Rows of { id:, title:, score: }, best score first, ties by id. A doc
    # that shares no dimension with the query is not in the result. The read
    # skips the query cache, so a repeat search after a raw write sees it.
    def search(weights, table: table_name, limit: SEARCH_LIMIT)
      sql = search_sql(weights, table: table, limit: limit)
      connection.uncached { connection.select_rows(sql) }
        .map { |id, title, distance| { id: id, title: title, score: distance.to_f } }
        .sort_by { |row| [-row[:score], row[:id].to_s] }
    end

    # Every doc, read with LIST_SQL, sorted by id.
    def listing
      find_by_sql(LIST_SQL).sort_by { |doc| doc.id.to_s }
    end

    # Deletes each sample id, then creates the sample, so a re-run writes
    # the same rows.
    def seed!
      SAMPLES.each do |attrs|
        where(id: attrs[:id]).delete_all
        create!(attrs)
      end
    end

    private

    # The name goes into the SQL text, so it is a lowercase identifier.
    def collection_name(name)
      raise ArgumentError, "invalid collection name: #{name.inspect}" unless name.to_s.match?(/\A[a-z][a-z0-9_]*\z/)

      name
    end
  end
end
