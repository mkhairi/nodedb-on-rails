require "test_helper"

# The tool pages share the top bar of the split pages and use the full width.
class ToolPagesTest < ActionDispatch::IntegrationTest
  setup { skip_if_daemon_down! }

  {
    "/metrics" => "Timeseries", "/page_views" => "Columnar", "/elevation_grids" => "Array",
    "/embeddings" => "Vector search", "/embeddings/hybrid" => "Hybrid search", "/sparse_docs" => "Sparse search",
    "/kv_sessions" => "KV store", "/order_feed" => "Order feed", "/server_info" => "Server info",
    "/locations/near" => "Radius map", "/social_nodes/graph" => "3D graph", "/social_nodes/recommend" => "Recommendations"
  }.each do |path, title|
    test "#{path} has the top bar and the full width" do
      get path
      assert_response :success
      assert_select "h1", 1
      assert_select "main .sticky header h1", text: title
      assert_select "main .sticky button[aria-controls=sidebar]", 1
      assert_select "main .max-w-6xl", 0
      assert_select "main a", text: "Use case", count: 0
    end
  end

  test "home and docs keep a readable width" do
    [root_path, docs_path].each do |path|
      get path
      assert_select "main > .max-w-6xl", 1
      assert_select "main .sticky", 0
    end
  end
end
