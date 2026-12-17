require "test_helper"

# The tool pages share the top bar of the split pages and use the full width.
class ToolPagesTest < ActionDispatch::IntegrationTest
  {
    "/metrics" => "Timeseries", "/page_views" => "Columnar", "/elevation_grids" => "Array",
    "/kv_sessions" => "KV Store", "/order_feed" => "Order feed", "/server_info" => "Server info"
  }.each do |path, title|
    test "#{path} has the top bar and the full width" do
      skip_if_daemon_down!
      get path
      assert_response :success
      assert_select "h1", 1
      assert_select "main .sticky header h1", text: title
      assert_select "main .sticky button[aria-controls=sidebar]", 1
      assert_select "main .max-w-6xl", 0
      assert_select "main a", text: "Use case", count: 0
    end
  end

  test "the bar holds the actions of the page" do
    skip_if_daemon_down!
    get order_feed_path
    [ [ "Place an order", order_feed_path ], [ "Rush hour: 50 orders", rush_order_feed_path ] ].each do |name, path|
      assert_select "main .sticky form[action=?] button[title='#{name}']", path, text: name
    end
  end

  test "home and docs have the top bar and keep a readable width" do
    [ root_path, docs_path ].each do |path|
      get path
      assert_select "main > .max-w-6xl", 1
      assert_select "main .sticky button[aria-controls=sidebar]", 1
    end
  end
end
