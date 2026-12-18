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
    marker = "/pane-#{run}/intro"
    [ [ "MY", "desktop", 10.0 ], [ "SG", "mobile", 900.0 ] ].each_with_index do |(country, device, ms), i|
      PageView.create!(id: "t_pv_#{run}_#{i}", path: marker, country: country, device: device, latency_ms: ms, bytes: 100)
    end

    get page_view_page_path(id: marker.delete_prefix("/"))
    assert_response :success
    assert_split detail: /#{Regexp.escape(marker)}/
    assert_select "#{row(page_view_page_path(id: marker.delete_prefix("/")))}[aria-current=page]", 1
    assert_select "#detail [data-open]"
    assert_select "#breakdown tbody tr", 2
    assert_select "#breakdown meter[value='900.0']", 1
    assert_select "#detail .query-line code", text: PageView.path_breakdown_sql(path: marker)

    get page_view_page_path(id: marker.delete_prefix("/"), country: "MY")
    assert_select "#breakdown tbody tr", 1
    assert_select "#country-filter a[aria-current=page][href^='#{page_view_page_path(id: marker.delete_prefix("/"))}']", text: "MY"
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

  test "POST /page_views with a bad latency or path writes nothing" do
    marker = "bad-#{SecureRandom.hex(4)}"
    { { path: "/#{marker}", latency_ms: "fast" } => /Latency/, { path: marker, latency_ms: "5" } => /Path must start with \// }.each do |fields, message|
      post page_views_path, params: { page_view: fields.merge(country: "MY", device: "mobile", bytes: "2048") }
      assert_response :unprocessable_entity
      assert_split detail: message
      assert_empty PageView.where(path: fields[:path]).to_a
    end
  ensure
    delete_rows(marker, "/#{marker}")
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
