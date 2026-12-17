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
    assert_no_match CDN, response.body
  end

  test "every stylesheet, script and font the layout links answers" do
    get "/docs"
    tabler = css_select("head link[href^='/assets/tabler-icons.min-']").first&.[]("href") || flunk("no Tabler CSS")
    urls = css_select("head link[rel=stylesheet]").map { _1["href"] } +
           JSON.parse(css_select("head script[type=importmap]").first.text)["imports"].values
    urls.each { |url| get url; assert_response :success, url }

    get tabler
    fonts = response.body.scan(%r{url\(["']?(/assets/[^"')?]+)}).flatten.uniq
    assert_operator fonts.size, :>=, 40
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
    assert_includes response.body, ActionController::Base.helpers.asset_path("images/marker-icon.png")
  end
end
