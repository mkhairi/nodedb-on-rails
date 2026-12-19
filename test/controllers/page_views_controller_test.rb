require "test_helper"

# Columnar engine page. NodeDB runs the GROUP BY and the filtered scans.
# Every write sets `id`, and each test that writes removes its rows.
class PageViewsControllerTest < ActionDispatch::IntegrationTest
  setup { skip_if_daemon_down! }

  test "GET /page_views shows the paths beside the use case" do
    get page_views_path
    assert_split detail: /Use case/
    assert_select "#use-case pre code", minimum: 2
    assert_includes response.body, CGI.escapeHTML(PageView::BY_COUNTRY_DEVICE_SQL)
    assert_includes response.body, CGI.escapeHTML(PageView::SLOW_SQL)
    assert_select "#by-country"
    assert_select "#list-pane .query-line code", text: PageView.path_stats_sql
    assert_select "#list-pane > div a[data-turbo-frame=detail]", PageView.path_stats.size
    assert_select "#sidebar a[aria-current=page]", count: 1, text: /Columnar/
  end

  test "the use case pane draws the load time histogram with p50 and p95, and views per country" do
    path = "/hist-#{SecureRandom.hex(4)}"
    [ 120, 180, 950 ].each_with_index do |ms, i|
      PageView.create!(id: "t_pv_#{path[6..]}_#{i}", path: path, country: "ID", device: "mobile", latency_ms: ms, bytes: 100)
    end

    get page_views_path
    counts = PageView.latency_histogram
    assert_operator counts[1], :>=, 2
    assert_select "#latency [data-bucket]", counts.size
    assert_select "#latency [data-bucket='1'][title=?]", "100 to under 200 ms: #{counts[1]} views"
    [ PageView.latency_histogram_sql, PageView.percentile_sql(0.5), PageView.percentile_sql(0.95) ].each do |sql|
      assert_includes response.body, CGI.escapeHTML(sql)
    end
    # One query per percentile, so the two marks differ.
    p50, p95 = [ 0.5, 0.95 ].map { |q| PageView.percentile(q) }
    assert_operator p50, :<, p95
    assert_select "#latency [data-percentile=p50]", text: /p50 #{p50.round} ms/
    assert_select "#latency [data-percentile=p95]", text: /p95 #{p95.round} ms/

    views = PageView.by_country_device.group_by { |row| row[:country] }.transform_values { |rows| rows.sum { |row| row[:views] } }
    views.each do |country, n|
      assert_select "#countries a[href=?][data-turbo-frame=_top]", page_views_path(country: country), text: /#{country}.*#{n.to_fs(:delimited)}/m
    end

    get page_views_path(country: "ID")
    assert_select "#latency h3", text: /ID/
    assert_select "#latency [data-bucket]", PageView.latency_histogram(country: "ID").size
    assert_operator PageView.latency_histogram(country: "ID").sum, :<, counts.sum
    assert_select "#countries a[aria-current=page]", count: 1, text: /ID/
    assert_nil PageView.percentile(0.5, country: "ZZ")
  ensure
    delete_rows(path)
  end

  # A view of 999,999 ms passes validation. The last bucket holds it, so the
  # chart keeps MAX_BUCKETS bars.
  test "a very slow view lands in the last bucket instead of stretching the chart" do
    path = "/slow-#{SecureRandom.hex(4)}"
    PageView.create!(id: "t_pv_#{path[6..]}", path: path, country: "SG", device: "desktop", latency_ms: 999_999, bytes: 1)
    get page_views_path
    last = PageView::MAX_BUCKETS - 1
    assert_select "#latency [data-bucket]", PageView::MAX_BUCKETS
    assert_select "#latency [data-bucket='#{last}'][title^=?]", "#{last * PageView::BUCKET_MS} ms and up"
  ensure
    delete_rows(path)
  end

  test "country filter narrows the list to that country and stays in the row links" do
    run   = SecureRandom.hex(4)
    paths = { "SG" => "/filter-sg-#{run}", "MY" => "/filter-my-#{run}" }
    paths.each_with_index do |(country, path), i|
      PageView.create!(id: "t_pv_#{run}_#{i}", path: path, country: country, device: "desktop",
                       latency_ms: 10.0, bytes: 100)
    end

    get page_views_path, params: { country: "SG" }
    assert_response :success
    assert_select "#country-filter a[aria-current=page]", count: 1, text: "SG"
    assert_select "#country-filter a[href='?country=MY']", text: "MY"
    assert_select "#country-filter a[href='?']", text: "All"
    assert_select "#{row(page_view_page_path(id: paths["SG"].delete_prefix("/")))}[href$='country=SG']", 1
    assert_select row(page_view_page_path(id: paths["MY"].delete_prefix("/"))), 0
    assert_select "#list-pane .query-line code", text: PageView.path_stats_sql(country: "SG")
  ensure
    delete_rows(paths&.values)
  end

  test "an unknown country reads as All" do
    get page_views_path, params: { country: "ZZ' OR '1'='1" }
    assert_response :success
    assert_select "#country-filter a[aria-current=page]", count: 1, text: "All"
    assert_select "#list-pane .query-line code", text: PageView.path_stats_sql
  end

  test "a path opens in the pane with its load time per country and device" do
    run    = SecureRandom.hex(4)
    marker = "/pane-#{run}/intro.html" # a dot stays in the path
    [ [ "MY", "desktop", 10.0 ], [ "SG", "mobile", 900.0 ] ].each_with_index do |(country, device, ms), i|
      PageView.create!(id: "t_pv_#{run}_#{i}", path: marker, country: country, device: device, latency_ms: ms, bytes: 100)
    end

    get page_view_page_path(id: marker.delete_prefix("/"))
    assert_response :success
    assert_split detail: /#{Regexp.escape(marker)}/
    assert_select "#{row(page_view_page_path(id: marker.delete_prefix("/")))}[aria-current=page]", 1
    assert_select "#detail [data-open]"
    assert_select "#breakdown tbody tr", 2
    # optimum 0 keeps the warning colour on the slow end, whatever the max.
    assert_select "#breakdown meter[optimum='0'][high='#{PageView::SLOW_MS}'][value='900.0'][aria-label]", 1
    assert_select "#breakdown tbody tr", text: /slow/, count: 1
    assert_select "#detail .query-line code", text: PageView.path_breakdown_sql(path: marker)

    get page_view_page_path(id: marker.delete_prefix("/"), country: "MY")
    assert_select "#breakdown tbody tr", 1
    assert_select "#country-filter a[aria-current=page]", text: "MY"

    # No views from US: an empty pane, not the missing one.
    get page_view_page_path(id: marker.delete_prefix("/"), country: "US")
    assert_response :success
    assert_split detail: /No views from US on this path/
    refute_select "#breakdown"
  ensure
    delete_rows(marker)
  end

  test "a path with no views shows the missing pane" do
    get "/page_views/paths/nothing-#{SecureRandom.hex(4)}"
    assert_response :not_found
    assert_split detail: /No path has this id/
  end

  test "the new view form targets the whole page" do
    get new_page_view_path
    assert_split detail: /Record a page view/
    assert_select "#detail form[data-turbo-frame=_top] input[name='page_view[path]']"
  end

  test "the rollups return numbers computed over the rows" do
    run    = SecureRandom.hex(4)
    marker = "/rollup-#{run}"
    [ 10.0, 30.0 ].each_with_index do |ms, i|
      PageView.create!(id: "t_pv_#{run}_#{i}", path: marker, country: "MY", device: "desktop",
                       latency_ms: ms, bytes: 200)
    end

    row = PageView.path_stats(country: "MY").find { |r| r[:path] == marker }
    assert row, "no per-path row for #{marker}"
    assert_equal 2, row[:views]
    assert_in_delta 10.0, row[:min_ms], 0.001
    assert_in_delta 20.0, row[:avg_ms], 0.001
    assert_in_delta 30.0, row[:max_ms], 0.001

    group = PageView.by_country_device.find { |r| r[:country] == "MY" && r[:device] == "desktop" }
    assert group, "no MY desktop group"
    assert_operator group[:views], :>=, 2
    assert_operator group[:bytes], :>=, 400
  ensure
    delete_rows(marker)
  end

  test "POST /page_views records a row and opens its path" do
    marker = "/post-#{SecureRandom.hex(4)}"
    post page_views_path, params: { page_view: { path: marker, country: "MY", device: "mobile",
                                                 latency_ms: "42.5", bytes: "2048" } }
    assert_redirected_to page_view_page_path(id: marker.delete_prefix("/"))
    follow_redirect!
    assert_equal "Page view recorded.", flash[:notice]
    assert_select "#breakdown tbody tr", 1

    rows = PageView.where(path: marker).to_a
    assert_equal 1, rows.size
    assert_equal [ "MY", "mobile", 2048 ], [ rows.first.country, rows.first.device, rows.first.bytes.to_i ]
    assert_in_delta 42.5, rows.first.latency_ms.to_f, 0.001
    assert_match(/\A[0-9a-f-]{36}\z/, rows.first.id)
  ensure
    delete_rows(marker)
  end

  test "POST /page_views with a bad value writes nothing and keeps the filter" do
    marker = "/bad-#{SecureRandom.hex(4)}"
    { { latency_ms: "fast" } => /Latency/, { path: marker.delete_prefix("/") } => /Path must start with \//,
      { bytes: "99999999999" } => /Bytes must be less than/, { latency_ms: "1e400" } => /Latency/ }.each do |fields, message|
      post page_views_path(country: "SG"), params: { page_view: { path: marker, country: "MY", device: "mobile",
                                                                  latency_ms: "5", bytes: "2048" }.merge(fields) }
      assert_response :unprocessable_entity
      assert_split detail: message
      assert_select "#country-filter a[aria-current=page]", text: "SG"
    end
    assert_empty PageView.where(path: [ marker, marker.delete_prefix("/") ]).to_a
  ensure
    delete_rows(marker, marker.delete_prefix("/"))
  end

  test "a path that cannot round-trip through its pane URL is invalid" do
    [ "/docs/", "//", "/a//b", "/a/../b", "/./a", "/a b", "/a?b", "/a#b", "/#{"a" * 200}" ].each do |path|
      refute PageView.new(path: path, country: "MY", device: "mobile", latency_ms: 1, bytes: 1).valid?, path
    end
    [ "/", "/docs", "/docs/intro.html", "/.well-known", "/a..b", "/%C3%A9" ].each do |path|
      assert PageView.new(path: path, country: "MY", device: "mobile", latency_ms: 1, bytes: 1).valid?, path
    end
  end

  private

  # One id per statement: NodeDB rejects a multi-key predicate DELETE.
  def delete_rows(*paths)
    paths.flatten.compact.each do |path|
      PageView.where(path: path).pluck(:id).each { |id| PageView.where(id: id).delete_all }
    end
  rescue StandardError
    nil
  end
end
