require "application_system_test_case"

class OrderFeedTest < ApplicationSystemTestCase
  test "the feed refreshes" do
    visit "/order_feed"
    assert_selector "#feed-status", text: /Last update/, wait: 5
    assert_operator count_requests("/order_feed/live") { sleep 2.5 }, :>=, 1
    assert_no_browser_errors
  end

  # Rails admits Safari 17.2 and Firefox 121 as modern. Both lack
  # AbortSignal.any, which came in Safari 17.4 and Firefox 124.
  test "the feed refreshes without AbortSignal.any" do
    visit "/docs"
    execute_script("delete AbortSignal.any")
    find("#sidebar a[href='/order_feed']").click
    assert_selector "#feed-status", text: /Last update/, wait: 5
    assert_equal "undefined", evaluate_script("typeof AbortSignal.any"), "the visit loaded a new document"
    assert_operator count_requests("/order_feed/live") { sleep 2.5 }, :>=, 1
    assert_no_text "Updates paused"
    assert_no_browser_errors
  end

  test "leaving the page stops the refresh" do
    visit "/order_feed"
    assert_selector "#feed-status", text: /Last update/, wait: 5
    find("#sidebar a[href='/docs']").click
    assert_current_path "/docs"
    sleep 0.5 # a request sent before the leave can still finish

    assert_equal 0, count_requests("/order_feed/live") { sleep 4.5 }
    assert_no_browser_errors
  end
end
