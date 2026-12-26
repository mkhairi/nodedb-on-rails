require "test_helper"

# Graph algorithms on the follow graph: Louvain communities and weakly
# connected components. Other tests add people to social_nodes, so each
# test builds its own isolated triangles and asserts on those.
class SocialNodeTest < ActiveSupport::TestCase
  TRIANGLE = [ %w[a b], %w[b c], %w[c a] ].freeze

  setup { skip_if_daemon_down! }

  test "Louvain puts each isolated triangle in one community of its own" do
    with_triangles(2) do |left, right|
      groups = SocialNode.communities[:groups]
      assert_includes groups, left.sort
      assert_includes groups, right.sort
      assert_operator SocialNode.communities[:modularity], :>, 0
    end
  end

  test "communities run largest first, ties by the smallest id" do
    with_triangles(2) do |left, right|
      groups = SocialNode.communities[:groups]
      assert_equal groups.map(&:size).sort.reverse, groups.map(&:size)
      assert_operator groups.index(left.sort), :<, groups.index(right.sort)
      assert(groups.all? { |ids| ids == ids.sort })
    end
  end

  test "the component count matches a union-find over the follows and every person" do
    before = SocialNode.component_count
    assert_equal union_find_count, before
    with_triangles(2) do
      assert_equal before + 2, SocialNode.component_count
      loner = "p_loner_#{SecureRandom.hex(3)}"
      SocialNode.create!(id: loner, name: loner)
      # NodeDB gives no WCC row to a person without follows.
      assert_equal before + 3, SocialNode.component_count
      assert_equal union_find_count, SocialNode.component_count
    ensure
      SocialNode.where(id: loner).delete_all if loner
    end
  end

  test "the statements name Louvain at resolution 0.5 and WCC" do
    assert_equal "GRAPH ALGO LOUVAIN ON social_nodes RESOLUTION 0.5", SocialNode.communities_sql
    assert_equal "GRAPH ALGO WCC ON social_nodes", SocialNode.components_sql
  end

  test "path_sql is the statement graph_path runs" do
    statements = []
    record = ->(*, payload) { statements << payload[:sql] }
    ActiveSupport::Notifications.subscribed(record, "sql.active_record") do
      SocialNode.shortest_path("alice", "lena", max_depth: 4)
    end
    assert_equal [ SocialNode.path_sql("alice", "lena", max_depth: 4) ], statements.grep(/\AGRAPH PATH/)
  end

  test "shortest_path between unknown ids is empty" do
    a, b = Array.new(2) { "ghost_#{SecureRandom.hex(3)}" }
    assert_equal [], SocialNode.shortest_path(a, b)
  end

  private

  # Yields the ids of n triangles, each joined to nothing else.
  def with_triangles(n)
    tag = SecureRandom.hex(3)
    triangles = Array.new(n) { |i| %w[a b c].to_h { |k| [ k, "tri#{i}_#{k}_#{tag}" ] } }
    triangles.each do |ids|
      ids.each_value { |id| SocialNode.create!(id: id, name: id) }
      TRIANGLE.each { |from, to| SocialNode.graph_insert_edge(from: ids[from], to: ids[to], type: "follows") }
    end
    yield(*triangles.map(&:values))
  ensure
    triangles&.each do |ids|
      TRIANGLE.each { |from, to| SocialNode.graph_delete_edge(from: ids[from], to: ids[to], type: "follows") rescue nil }
      SocialNode.where(id: ids.values).delete_all
    end
  end

  def union_find_count
    edges = SocialNode.follow_edges
    parent = (SocialNode.pluck(:id) + edges.flatten).uniq.to_h { |id| [ id, id ] }
    root = ->(id) { parent[id] == id ? id : (parent[id] = root.(parent[id])) }
    edges.each { |a, b| parent[root.(a)] = root.(b) }
    parent.keys.map(&root).uniq.size
  end
end
