require "test_helper"

# Columnar engine page. NodeDB runs the GROUP BY and the filtered scans.
# Every write sets `id`, and each test that writes removes its rows.
class PageViewsControllerTest < ActionDispatch::IntegrationTest
  setup { skip_if_daemon_down! }

  test "GET /page_views renders the use-case panel, both rollups and the form" do
    get page_views_path
    assert_response :success
    assert_select "#use-case pre code", minimum: 3
    assert_includes response.body, CGI.escapeHTML(PageView::BY_COUNTRY_DEVICE_SQL)
    assert_includes response.body, CGI.escapeHTML(PageView.path_stats_sql)
    assert_includes response.body, CGI.escapeHTML(PageView::SLOW_SQL)
    assert_select "#by-country"
    assert_select "#by-path"
    assert_select "#record form"
    assert_select "#sidebar a[aria-current=page]", count: 1, text: /Columnar/
    refute_select ".alert"
  end

  test "country filter narrows the per-path table to that country" do
    run   = SecureRandom.hex(4)
    paths = { "SG" => "/filter-sg-#{run}", "MY" => "/filter-my-#{run}" }
    paths.each_with_index do |(country, path), i|
      PageView.create!(id: "t_pv_#{run}_#{i}", path: path, country: country, device: "desktop",
                       latency_ms: 10.0, bytes: 100)
    end

    get page_views_path, params: { country: "SG" }
    assert_response :success
    assert_select "#by-path a.btn[data-variant=secondary]", count: 1
    assert_select "#by-path a.btn[data-variant=secondary]", text: "SG"
    assert_select "#by-path td code", text: paths["SG"]
    assert_select "#by-path td code", text: paths["MY"], count: 0
    assert_includes response.body, CGI.escapeHTML(PageView.path_stats_sql(country: "SG"))
  ensure
    delete_rows(paths&.values)
  end

  test "an unknown country reads as All" do
    get page_views_path, params: { country: "ZZ' OR '1'='1" }
    assert_response :success
    assert_select "#by-path a.btn[data-variant=secondary]", count: 1
    assert_select "#by-path a.btn[data-variant=secondary]", text: "All"
    assert_includes response.body, CGI.escapeHTML(PageView.path_stats_sql)
    refute_select ".alert"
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

  test "POST /page_views records a row readable through the model" do
    marker = "/post-#{SecureRandom.hex(4)}"
    post page_views_path, params: { page_view: { path: marker, country: "MY", device: "mobile",
                                                 latency_ms: "42.5", bytes: "2048" } }
    assert_redirected_to page_views_path
    follow_redirect!
    assert_equal "Page view recorded.", flash[:notice]

    rows = PageView.where(path: marker).to_a
    assert_equal 1, rows.size
    assert_equal [ "MY", "mobile", 2048 ], [ rows.first.country, rows.first.device, rows.first.bytes.to_i ]
    assert_in_delta 42.5, rows.first.latency_ms.to_f, 0.001
    assert_match(/\A[0-9a-f-]{36}\z/, rows.first.id)
  ensure
    delete_rows(marker)
  end

  test "POST /page_views with a non-numeric latency writes nothing" do
    marker = "/bad-#{SecureRandom.hex(4)}"
    post page_views_path, params: { page_view: { path: marker, country: "MY", device: "mobile",
                                                 latency_ms: "fast", bytes: "2048" } }
    assert_redirected_to page_views_path
    follow_redirect!
    assert_match(/Latency/, flash[:alert].to_s)
    assert_empty PageView.where(path: marker).to_a
  ensure
    delete_rows(marker)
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
