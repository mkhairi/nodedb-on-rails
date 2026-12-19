require "application_system_test_case"

class OrderFeedTest < ApplicationSystemTestCase
  include FeedTables

  # A morph sets the attributes the server sends, so the poll must carry
  # pane=about and must leave an open query line open.
  test "the feed refreshes and keeps the use case pane and an open query line" do
    visit "/order_feed?pane=about"
    find("#list-pane .query-line summary").click
    assert_selector "#feed-status", text: /Last update/, wait: 5
    assert_operator count_requests("/order_feed/live") { sleep 2.5 }, :>=, 1
    assert_selector "#list-pane details.query-line[open]"
    assert_selector "#stations input[name=pane][value=about]", count: 9, visible: :all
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

  # The list renders once per full load. The poll morphs its rows, so a new
  # order shows up and the open order keeps its mark.
  test "the poll adds a new order and keeps the open row marked" do
    id = FeedOrder.place!(1).first
    visit "/order_feed"
    find("#list-pane a[href^='/order_feed/orders/#{id}']").click
    assert_selector "#detail h2", text: id
    assert_current_path "/order_feed/orders/#{id}"

    other = FeedOrder.place!(1).first
    assert_selector "#list-pane a[href^='/order_feed/orders/#{other}']", wait: 5
    assert_selector "#list-pane a[aria-current=page][href^='/order_feed/orders/#{id}']"
    assert_selector "#detail h2", text: id
    assert_no_browser_errors
  end

  # The chart samples the station cards every 2 s. A station button loads the
  # page again, and the chart is permanent, so it keeps its samples.
  test "the queue chart rises on a rush and keeps its samples across a station button" do
    visit "/order_feed"
    find("button[title='Rush hour: 50 orders']").click
    kitchen = "#queue-chart polyline[data-station=kitchen]"
    assert_selector "#{kitchen}[points$=',0']", visible: :all, wait: 6

    find("button[aria-label='Process 10, kitchen']").click
    assert_selector "#station-kitchen [data-waiting]", text: "40"
    assert_selector "#{kitchen}[points$=',20'][points*=',0 ']", visible: :all, wait: 6
    assert_selector "#queue-chart polyline[data-station=courier][points$=',0']", visible: :all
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
