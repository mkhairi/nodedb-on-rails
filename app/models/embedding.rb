class Embedding < ApplicationRecord
  include NodeDB::Vector

  self.table_name         = "embeddings"
  self.primary_key        = "id"
  self.inheritance_column = :_type_disabled

  vector_column :embedding, dim: 3

  # The `embeddings` collection is schemaless, so `title` and `topic`
  # are undeclared fields. Vector SEARCH returns them with the id, the
  # surrogate and the distance, and a plain scan reads them too. The
  # demo's catalog is this fixed seed set (also used by db/seeds.rb).
  # Three "topic" axes: [systems, ml, product]. Titles cluster so a
  # query vector lands on a coherent neighbourhood rather than an
  # arbitrary row — searching [0.9, 0.1, 0.1] should return the
  # systems documents, not a scatter.
  SAMPLES = [
    { id: "seed_e01", topic: "systems", title: "Sharding strategies for multi-model stores", vec: [0.92, 0.08, 0.15] },
    { id: "seed_e02", topic: "systems", title: "Write-ahead logging and crash recovery",     vec: [0.88, 0.05, 0.10] },
    { id: "seed_e03", topic: "systems", title: "Connection pooling under burst load",        vec: [0.85, 0.12, 0.22] },
    { id: "seed_e04", topic: "ml",      title: "Approximate nearest neighbour indexes",      vec: [0.55, 0.75, 0.18] },
    { id: "seed_e05", topic: "ml",      title: "Embedding models for retrieval",             vec: [0.20, 0.94, 0.16] },
    { id: "seed_e06", topic: "ml",      title: "Fine-tuning vs prompt engineering",          vec: [0.10, 0.90, 0.30] },
    { id: "seed_e07", topic: "ml",      title: "Evaluating RAG pipelines",                   vec: [0.25, 0.82, 0.40] },
    { id: "seed_e08", topic: "product", title: "Pricing tiers that survive contact",         vec: [0.12, 0.20, 0.91] },
    { id: "seed_e09", topic: "product", title: "Onboarding funnels and activation",          vec: [0.08, 0.25, 0.88] },
    { id: "seed_e10", topic: "product", title: "Support triage without a support team",      vec: [0.30, 0.15, 0.80] }
  ].freeze

  TOPICS = SAMPLES.map { |s| s[:topic] }.uniq.freeze

  # Shown on the index page and run as written. `topic` is an
  # undeclared field: the collection has no schema to add it to.
  TOPIC_COUNTS_SQL = "SELECT topic, COUNT(*) AS n FROM embeddings GROUP BY topic ORDER BY topic".freeze

  def self.topic_counts
    connection.select_all(TOPIC_COUNTS_SQL).to_a
              .reject { |row| row["topic"].nil? }
              .to_h { |row| [row["topic"], row["n"].to_i] }
  end

  def self.by_topic_sql(topic)
    "SELECT id, title, topic FROM #{table_name} WHERE topic = #{connection.quote(topic)} ORDER BY id"
  end

  POINTS_SQL = "SELECT id, title, topic, embedding FROM embeddings".freeze

  # Every stored vector, for the 3D view. pgwire renders a vector as
  # "[x,y,z]" text. The native transport returns an Array.
  def self.points
    connection.select_all(POINTS_SQL).map do |row|
      { id: row["id"], title: row["title"], topic: row["topic"], vec: parse_vector(row["embedding"]) }
    end
  end

  def self.parse_vector(value)
    list = value.is_a?(String) ? JSON.parse(value.tr("{}", "[]")) : Array(value)
    list.map(&:to_f)
  end

  # Insert one row via a raw ARRAY[...] literal (the form NodeDB's
  # schemaless collection + vector index accept).
  def self.insert_vector(id:, title:, vec:, topic: nil)
    conn = connection
    topic_column, topic_value = topic.present? ? [", topic", ", #{conn.quote(topic)}"] : ["", ""]
    conn.execute(
      "INSERT INTO #{table_name} (id, title#{topic_column}, embedding) VALUES (" \
      "#{conn.quote(id)}, #{conn.quote(title)}#{topic_value}, ARRAY[#{vec.map(&:to_f).join(', ')}])"
    )
  end
end
