class Post < ApplicationRecord
  include NodeDB::FullTextSearch

  self.table_name  = "posts"
  self.primary_key = "id"

  fts_column :body, language: "english"

  before_create { self.id ||= SecureRandom.uuid }

  # Shown on the index page and run as written.
  TOPIC_FACETS_SQL = "SELECT topic, COUNT(*) AS n FROM posts GROUP BY topic ORDER BY topic".freeze

  def self.topic_facets
    connection.select_all(TOPIC_FACETS_SQL).to_a
              .reject { |row| row["topic"].nil? }
              .to_h { |row| [ row["topic"], row["n"].to_i ] }
  end

  # BM25-ranked search over the indexed body, best match first. The
  # topic filter is a plain column predicate next to text_match().
  def self.ranked_search_sql(query, topic: nil, fuzzy: false, limit: 20)
    term  = connection.quote(query)
    match = fuzzy ? "text_match(body, #{term}, fuzzy => true)" : "text_match(body, #{term})"
    sql   = "SELECT id, title, body, topic, bm25_score(body, #{term}) AS score " \
            "FROM posts WHERE #{match}"
    sql += " AND topic = #{connection.quote(topic)}" if topic.present?
    "#{sql} ORDER BY score DESC LIMIT #{limit.to_i}"
  end

  def self.ranked_search(query, **options)
    connection.select_all(ranked_search_sql(query, **options)).to_a
  end
end
