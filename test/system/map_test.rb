require "application_system_test_case"

class MapTest < ApplicationSystemTestCase
  TILES = /tiles\.openfreemap\.org/

  test "the map draws a marker per site, also after Back" do
    visit "/locations"
    sites = JSON.parse(find("#map")["data-map-points-value"]).size
    assert_operator sites, :>, 0
    assert_selector "#map .maplibregl-marker.map-dot", count: sites

    find("#sidebar a[href='/docs']").click
    assert_current_path "/docs"
    go_back
    assert_current_path "/locations"
    assert_selector "#map .maplibregl-canvas", count: 1
    assert_selector "#map .maplibregl-marker.map-dot", count: sites
    assert live_map?, "no live map after Back"
    assert_no_browser_errors(ignore: TILES)
  end

  # The model checks only that lat is a number. MapLibre throws on a
  # latitude past a pole, which stopped the whole map.
  test "a site stored past a pole still draws on the map" do
    site = Location.create!(id: "map_pole_#{SecureRandom.hex(4)}", name: "Past the pole", lat: 95.0, lon: 10.0)
    visit "/locations"
    sites = JSON.parse(find("#map")["data-map-points-value"]).size
    # Mercator ends near 85 degrees, so the dot is drawn but out of view.
    assert_selector "#map .maplibregl-marker.map-dot", count: sites, visible: :all
    assert_selector "#map .maplibregl-marker.map-dot[title='Past the pole']", count: 1, visible: :all
    assert live_map?, "no live map"
    assert_no_browser_errors(ignore: TILES)
  ensure
    site&.destroy
  end

  test "a site opens in the pane with one MapLibre and the other markers dimmed" do
    visit "/locations"
    points = JSON.parse(find("#map")["data-map-points-value"])
    assert_selector "#map .maplibregl-marker.map-dot", count: points.size
    find("#list-pane a[href='/locations/#{points.first["id"]}']").click
    assert_selector "#map[data-map-focus-value='#{points.first["id"]}']"
    assert_selector "#map .maplibregl-canvas", count: 1
    # The map zooms to the site, so the other markers sit outside its edge.
    assert_selector "#map .maplibregl-marker.map-dot", count: points.size, visible: :all
    assert_selector "#map .maplibregl-marker.map-dot.map-dot-dim", count: points.size - 1, visible: :all
    assert_selector "#map .maplibregl-marker.map-dot-focus", count: 1, visible: :all
    # The module loads once: a frame visit takes it from the module map.
    assert_equal 1, evaluate_script(<<~JS)
      performance.getEntriesByType("resource").filter((entry) => /\\/assets\\/maplibre-gl-(?!worker)[^/]*\\.js$/.test(entry.name)).length
    JS
    assert_no_browser_errors(ignore: TILES)
  end

  # The frame click caches the page with the map still drawn, so Back brings
  # a copy of the old map canvas.
  test "Back after a site opens in the pane shows one map" do
    visit "/locations"
    points = JSON.parse(find("#map")["data-map-points-value"])
    assert_selector "#map .maplibregl-marker.map-dot", count: points.size
    execute_script("window.loads = 0; document.addEventListener('turbo:load', () => window.loads++)")
    find("#list-pane a[href='/locations/#{points.first["id"]}']").click
    assert_selector "#map[data-map-focus-value]"
    # Back before Turbo ends the pane visit only changes the URL. Wait for it.
    page.document.synchronize(10) { raise Capybara::ExpectationNotMet unless evaluate_script("window.loads") >= 1 }
    go_back
    assert_current_path "/locations"
    assert_no_selector "#map[data-map-focus-value]"
    assert_selector "#map .maplibregl-canvas", count: 1
    assert_selector "#map .maplibregl-marker.map-dot", count: points.size
    assert live_map?, "no live map after Back"
    assert_no_browser_errors(ignore: TILES)
  end

  # OpenFreeMap Positron in the light theme and Dark in the dark one, after
  # mapcn. A theme change asks for the other style in place.
  test "the map asks for the style of the theme" do
    visit "/locations"
    assert_selector "#map .maplibregl-canvas", count: 1
    first = evaluate_script("document.documentElement.classList.contains('dark')") ? "dark" : "positron"
    other = first == "dark" ? "positron" : "dark"
    assert_equal "https://tiles.openfreemap.org/styles/#{first}", map_value("styleUrl")
    # Record what the map gets, without the network.
    on_map("map.setStyle = (...args) => (window.styles ||= []).push(args)")
    execute_script("nodedbTheme.toggle()")
    execute_script("nodedbTheme.toggle()")
    assert_equal [ [ "https://tiles.openfreemap.org/styles/#{other}", { "diff" => false } ],
                   [ "https://tiles.openfreemap.org/styles/#{first}", { "diff" => false } ] ], evaluate_script("window.styles")
    assert_no_browser_errors(ignore: TILES)
  end

  test "the radius map draws its zone as a ring at the radius" do
    visit "/locations/near?lat=40.7128&lon=-74.006&meters=5000000"
    assert_selector "#map .maplibregl-marker.map-origin[title=Center]", count: 1
    ring = map_value("zone")
    assert_equal ring.first, ring.last, "the ring closes"
    assert_operator ring.size, :>=, 32
    ring.each { |lon, lat| assert_in_delta 5_000_000, meters_between([ 40.7128, -74.006 ], [ lat, lon ]), 5_000 }
    assert_no_browser_errors(ignore: TILES)
  end

  # A style load replaces every layer. An inline empty style loads without
  # the network, so each load must draw the zone and the lines again.
  test "each style load draws the zone and the lines again" do
    visit "/locations/near?lat=40.7128&lon=-74.006&meters=5000000"
    assert_selector "#map .maplibregl-marker.map-origin", count: 1
    2.times do
      on_map("map.setStyle({ version: 8, sources: {}, layers: [] }, { diff: false })")
      page.document.synchronize(5) { raise Capybara::ExpectationNotMet unless on_map("return !!map.getLayer('zone-line') && !!map.getLayer('lines')") }
      assert_match(/\Argb\(/, map_value("map.getPaintProperty('zone-line', 'line-color')"))
    end
    assert_no_browser_errors(ignore: TILES)
  end

  # Around London at 5,000 km the radius holds the north pole. The edge
  # sweeps once around the globe, and the fill closes along the pole.
  test "a zone around one pole sweeps the globe" do
    visit "/locations/near?lat=51.5074&lon=-0.1278&meters=5000000"
    assert_selector "#map .maplibregl-marker.map-origin", count: 1
    edge = map_value("zone")
    assert_kind_of Array, edge, "a zone"
    assert_in_delta 360, edge.first.first - edge.last.first, 1e-6, "the edge sweeps 360 degrees"
    edge.each { |lon, lat| assert_in_delta 5_000_000, meters_between([ 51.5074, -0.1278 ], [ lat, lon ]), 5_000 }
    assert_equal [ 90, 90 ], map_value("fill").last(3).first(2).map(&:last), "the fill closes along the pole"
    assert_no_browser_errors(ignore: TILES)
  end

  test "the radius map draws no zone when the ring holds both poles" do
    visit "/locations/near?lat=40.7128&lon=-74.006&meters=15000000"
    assert_selector "#map .maplibregl-marker.map-origin", count: 1
    assert_nil map_value("zone")
    assert_no_browser_errors(ignore: TILES)
  end

  test "a click on the new site map writes the place into the form" do
    visit "/locations/new"
    assert_selector "#map .maplibregl-marker.map-dot.map-dot-focus[role=img][title='new site']", count: 1
    find("#map").click(x: 60, y: 60)
    assert_field "location[lat]", with: /\A-?\d+\.\d{6}\z/
    assert_field "location[lon]", with: /\A-?\d+\.\d{6}\z/
    assert_no_browser_errors(ignore: TILES)
  end

  private

  # A property of the map controller on #map, read through the Stimulus app.
  def map_value(name)
    evaluate_script("Stimulus.getControllerForElementAndIdentifier(document.getElementById('map'), 'map')?.#{name}")
  end

  # Runs js with `map` bound to the MapLibre map on #map.
  def on_map(js)
    execute_script("const map = Stimulus.getControllerForElementAndIdentifier(document.getElementById('map'), 'map').map; #{js}")
  end

  def live_map?
    map_value("map?.getContainer() === document.getElementById('map')")
  end

  def meters_between((lat1, lon1), (lat2, lon2))
    rad = Math::PI / 180
    a = Math.sin((lat2 - lat1) * rad / 2)**2 + Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * Math.sin((lon2 - lon1) * rad / 2)**2
    2 * 6_371_008.8 * Math.asin(Math.sqrt(a))
  end
end
