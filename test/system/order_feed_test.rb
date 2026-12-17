require "application_system_test_case"

class OrderFeedTest < ApplicationSystemTestCase
  test "the feed refreshes" do
    visit "/order_feed"
    assert_selector "#feed-status", text: /Last update/, wait: 5
    assert_no_browser_errors
  end

  test "leaving the page stops the refresh" do
    visit "/order_feed"
    assert_selector "#feed-status", text: /Last update/, wait: 5
    find("#sidebar a[href='/docs']").click
    assert_current_path "/docs"

    assert_equal 0, count_requests("/order_feed/live") { sleep 4.5 }
    assert_no_browser_errors
  end
end
