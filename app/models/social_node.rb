class SocialNode < ApplicationRecord
  include NodeDB::Graph

  self.table_name  = "social_nodes"
  self.primary_key = "id"

  # NodeDB schemaless collections only expose `id` to schema introspection;
  # declare the user-facing columns so AR's attribute writers exist.
  attribute :id,   :string
  attribute :name, :string

  # The id is one path segment of /social_nodes/:id. A slash has no URL, and
  # the reserved words are pages of their own or relative paths.
  validates :id, format: { with: %r{\A[^/]+\z}, message: "cannot hold a slash" },
                 exclusion: { in: %w[new graph recommend . ..], message: "is a reserved word" },
                 allow_blank: true

  # The statement behind graph_traverse(direction: :out).
  def self.traverse_sql(from, depth:)
    NodeDB::SQL::Graph.traverse(in_collection: table_name, from: connection.quote(from), depth: depth, direction: :out)
  end

  PAGERANK = { damping: 0.85, iterations: 20, tolerance: 1e-4 }.freeze

  # PageRank over the follows. A seed pulls the rank toward that person.
  def self.pagerank(seed: nil)
    graph_algo(:pagerank, **pagerank_options(seed))
  end

  # The statement behind pagerank.
  def self.pagerank_sql(seed: nil)
    NodeDB::SQL::Graph.algo(table: table_name, algo: :pagerank, **pagerank_options(seed))
  end

  def self.pagerank_options(seed)
    seed ? PAGERANK.merge(personalization: { seed => 1.0 }) : PAGERANK
  end
  private_class_method :pagerank_options

  # Louvain finds the seed's three teams at resolution 0.5. At the default,
  # 1.0, it splits Hana and Lena off as a fourth community.
  LOUVAIN = { resolution: 0.5 }.freeze

  def self.communities_sql = NodeDB::SQL::Graph.algo(table: table_name, algo: :louvain, **LOUVAIN)
  def self.components_sql = NodeDB::SQL::Graph.algo(table: table_name, algo: :wcc)

  # Louvain communities as sorted id lists, largest first, ties by the
  # smallest id. The order does not depend on NodeDB's community ids, so a
  # community keeps its colour between polls while its size rank holds.
  # NodeDB gives no row to a person without follows.
  def self.communities
    rows = graph_algo(:louvain, **LOUVAIN).to_a
    groups = rows.group_by { |row| row["community_id"].to_s }.values.map { |group| group.map { |row| row["node_id"] }.sort }
    { groups: groups.sort_by { |ids| [ -ids.size, ids.first ] }, modularity: rows.first&.fetch("modularity").to_f }
  end

  # Weakly connected components. NodeDB gives no WCC row to a person
  # without follows, and each of those is a component of its own.
  def self.component_count(people = pluck(:id))
    rows = graph_algo(:wcc).to_a
    rows.map { |row| row["component_id"].to_s }.uniq.size + (people.uniq - rows.map { |row| row["node_id"] }).size
  end

  # The statement behind shortest_path.
  def self.path_sql(from, to, max_depth: 6)
    "GRAPH PATH IN #{table_name} FROM #{connection.quote(from)} TO #{connection.quote(to)} " \
    "MAX_DEPTH #{max_depth.to_i} LABEL 'follows'"
  end

  # Shortest chain of follows from one person to another, as node ids. Empty
  # when no path fits inside max_depth.
  def self.shortest_path(from, to, max_depth: 6)
    graph_path(from: from, to: to, type: "follows", max_depth: max_depth)
  end

  # Every follow edge as [from, to], for the 3D graph. The IN clause keeps
  # MATCH on this collection's edges.
  FOLLOW_EDGES_SQL = "MATCH (a)-[:follows]->(b) IN social_nodes RETURN a, b".freeze

  def self.follow_edges
    rows = NodeDB::Graph.silence_libpq_noise { connection.select_all(FOLLOW_EDGES_SQL) }
    rows.map { |row| [ row["a"], row["b"] ] }.uniq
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
