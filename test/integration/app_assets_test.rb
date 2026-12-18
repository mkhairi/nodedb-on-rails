require "test_helper"

# The app serves its own CSS and JS: no page loads from a CDN, and every
# vendored file, font and image it links answers.
class AppAssetsTest < ActionDispatch::IntegrationTest
  CDN = %r{cdn\.jsdelivr\.net|unpkg\.com}

  test "the layout links the built CSS, the vendored CSS and the import map" do
    get "/docs"
    assert_response :success
    assert_select "head link[rel=stylesheet][href^='/assets/basecoat.cdn.min-']", 1
    assert_select "head link[rel=stylesheet][href^='/assets/tabler-icons.min-']", 1
    assert_select "head link[rel=stylesheet][href^='/assets/tailwind-']", 1
    assert_select "head script[type=importmap]", 1
    assert_includes JSON.parse(css_select("head script[type=importmap]").first.text)["imports"].keys, "basecoat"
    assert_select "head link[rel=modulepreload][href*='three-parts']", 0 # graph pages import it on demand
    assert_no_match CDN, response.body
    hrefs = css_select("head link[rel=stylesheet]").map { _1["href"] }
    assert_operator hrefs.index { _1.start_with?("/assets/basecoat.cdn.min-") }, :<,
                    hrefs.index { _1.start_with?("/assets/tailwind-") }
  end

  test "every stylesheet, script and font the layout links answers" do
    get "/docs"
    tabler = css_select("head link[href^='/assets/tabler-icons.min-']").first&.[]("href") || flunk("no Tabler CSS")
    urls = css_select("head link[rel=stylesheet]").map { _1["href"] } +
           JSON.parse(css_select("head script[type=importmap]").first.text)["imports"].values
    urls.each { |url| get url; assert_response :success, url }

    get tabler
    fonts = response.body.scan(%r{url\(["']?(/assets/[^"')?]+)}).flatten.uniq
    assert_equal 49, fonts.size
    assert_no_match %r{url\(["']?\./}, response.body
    fonts.each { |url| get url; assert_response :success, url }
  end

  test "the page libraries and the Leaflet images answer" do
    helpers = ActionController::Base.helpers
    %w[apexcharts.min.js leaflet.js 3d-force-graph.min.js leaflet.css
       images/marker-icon.png images/marker-icon-2x.png images/marker-shadow.png images/layers.png].each do |name|
      get helpers.asset_path(name)
      assert_response :success, name
    end
  end

  test "the built CSS holds the classes that engine_color builds" do
    get ActionController::Base.helpers.asset_path("tailwind.css")
    %w[lime yellow green purple sky pink orange indigo].each do |colour|
      assert_includes response.body, ".text-#{colour}-600{color:var(--color-#{colour}-600)}", colour
    end
  end

  test "Propshaft rewrites the image URLs in the Leaflet CSS" do
    get ActionController::Base.helpers.asset_path("leaflet.css")
    urls = response.body.scan(%r{url\(["']?([^"')]+)}).flatten - [ "#default#VML" ]
    assert_equal 3, urls.size
    urls.each { |url| assert_match %r{\A/assets/images/}, url; get url; assert_response :success, url }
  end

  test "application.js imports Basecoat ahead of Turbo" do
    get ActionController::Base.helpers.asset_path("application.js")
    assert_match(/import "basecoat"\s+import "@hotwired\/turbo-rails"/, response.body)
  end

  test "the chart pages load the vendored ApexCharts" do
    skip_if_daemon_down!
    { "/metrics/gauges" => "live-chart", "/elevation_grids" => "heatmap" }.each do |path, controller|
      get path
      assert_select "[data-controller=#{controller}][data-#{controller}-library-value^='/assets/apexcharts.min-']", 1
    end
  end

  %w[/ /metrics /elevation_grids /locations /social_nodes/graph /embeddings].each do |path|
    test "#{path} loads nothing from a CDN" do
      skip_if_daemon_down!
      get path
      assert_response :success
      assert_no_match CDN, response.body
    end
  end

  test "the radius map gives Leaflet the digested marker paths" do
    skip_if_daemon_down!
    get "/locations"
    assert_select "head link[rel=stylesheet][href^='/assets/leaflet-']", 1
    assert_select "#map[data-controller=map][data-map-library-value^='/assets/leaflet-']", 1
    %w[marker-icon.png marker-icon-2x.png marker-shadow.png].each do |name|
      assert_includes response.body, ActionController::Base.helpers.asset_path("images/#{name}")
    end
  end
end
