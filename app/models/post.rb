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
end
