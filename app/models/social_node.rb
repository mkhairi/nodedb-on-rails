class SocialNode < ApplicationRecord
  include NodeDB::Graph

  self.table_name  = "social_nodes"
  self.primary_key = "id"

  # NodeDB schemaless collections only expose `id` to schema introspection;
  # declare the user-facing columns so AR's attribute writers exist.
  attribute :id,   :string
  attribute :name, :string

  # Shortest chain of follows from one person to another. NodeDB returns
  # one row whose `result` is a JSON array of node ids, empty when no
  # path fits inside MAX_DEPTH.
  def self.path_sql(from, to, max_depth: 6)
    "GRAPH PATH IN #{table_name} FROM #{connection.quote(from)} TO #{connection.quote(to)} " \
    "MAX_DEPTH #{max_depth.to_i} LABEL 'follows'"
  end

  def self.shortest_path(from, to, max_depth: 6)
    rows = NodeDB::Graph.silence_libpq_noise { connection.select_all(path_sql(from, to, max_depth: max_depth)) }
    payload = rows.first&.fetch("result", nil) || []
    payload.is_a?(String) ? JSON.parse(payload) : payload
  end

  # People both `a` and `b` follow, as a Cypher-style pattern. Without
  # the IN clause MATCH reads the edges of every collection.
  def self.mutual_sql(a, b)
    "MATCH (a)-[:follows]->(m)<-[:follows]-(b) IN #{table_name} " \
    "WHERE a.id = #{connection.quote(a)} AND b.id = #{connection.quote(b)} RETURN m"
  end

  def self.mutual_follows(a, b)
    rows = NodeDB::Graph.silence_libpq_noise { connection.select_all(mutual_sql(a, b)) }
    rows.map { |row| row["m"] }.uniq.sort
  end
end
