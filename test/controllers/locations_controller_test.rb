require "test_helper"

# Locations store lat/lon FLOAT columns in a document_strict
# collection. Distances come from ST_Distance over ST_Point(lon, lat).
class LocationsControllerTest < ActionDispatch::IntegrationTest
  setup { skip_if_daemon_down! }

  test "GET /locations returns 200" do
    get locations_path
    assert_response :success
  end

  def with_location(name: "geo_#{SecureRandom.hex(4)}", lat: 0.0, lon: -150.0)
    location = Location.create!(name: name, lat: lat, lon: lon)
    yield location
  ensure
    Location.where(id: location.id).delete_all if location
  end

  def points = JSON.parse(css_select("#detail #map").first["data-map-points-value"])

  test "GET /locations shows the list, the map of all sites and the use case" do
    with_location do |site|
      get locations_path
      assert_split detail: /Use case/
      assert_select row(location_path(site)), text: /#{site.name}/
      assert_select "#list-pane .query-line summary", text: /#{Location.count} rows/
      assert_includes points, { "id" => site.id, "name" => site.name, "lat" => 0.0, "lon" => -150.0 }
      assert_select "#map[data-map-focus-value]", 0
      # The stylesheet is in <head>. The map controller gets the script path and loads it.
      assert_select "head link[rel=stylesheet][href*=maplibre-gl]", 1
      assert_select "head script[src*=maplibre]", 0
      assert_select "#map[data-map-library-value*='maplibre-gl-'][data-map-worker-value*='maplibre-gl-worker-']", 1
      assert_select "#detail script", 0
    end
  end

  test "an open site is in the focus of the map and lists its nearest neighbours" do
    with_location do |site|
      get location_path(site)
      assert_response :success
      assert_split detail: /#{site.name}/
      assert_select "#{row(location_path(site))}[aria-current=page]", 1
      assert_select "#map[data-map-focus-value='#{site.id}']", 1
      sql  = Location.nearest_sql(lat: 0.0, lon: -150.0, limit: 4)
      rows = Location.distance_rows(sql).map { |r| r["id"] }
      assert_equal site.id, rows.first
      assert_select "#detail .query-line code", text: sql
      # All rows of the query. The first one is the open site, so it has no link.
      assert_select "#nearest tbody tr", rows.size
      assert_equal rows.drop(1).map { |id| location_path(id) }, css_select("#nearest tbody a").map { |a| a["href"] }
    end
  end

  test "a site name is data, never markup" do
    with_location(name: "<img src=x onerror=alert(1)>") do |site|
      [ locations_path, location_path(site), near_locations_path(lat: 0.0, lon: -150.0, meters: 1_500) ].each do |path|
        get path
        assert_select "img[onerror]", 0
        assert_includes points.map { |point| point["name"] }, site.name
      end
    end
  end

  test "the form has a map picker, keeps the list on an error, and opens the new site" do
    name = "geo_#{SecureRandom.hex(4)}"
    get new_location_path
    assert_split detail: /Pin a location/
    assert_select "#map[data-map-pick-value]", 1
    assert_select "#detail form[data-turbo-frame=_top] input[name='location[lat]']"

    post locations_path, params: { location: { name: "", lat: 1.5, lon: 2.5 } }
    assert_response :unprocessable_entity
    assert_split detail: /Name can't be blank/
    assert_select "input[name='location[lat]'][value='1.5']"

    post locations_path, params: { location: { name: name, lat: 1.5, lon: 2.5 } }
    site = Location.find_by(name: name)
    assert_redirected_to location_path(site)
    delete location_path(site)
    assert_redirected_to locations_path
    assert_nil Location.find_by(id: site.id)
  ensure
    Location.where(name: name).delete_all
  end

  test "an unknown id answers 404 beside the list" do
    get location_path("no-such-site")
    assert_response :not_found
    assert_split detail: /no-such-site/
    delete location_path("no-such-site")
    assert_response :not_found
  end

  test "the nearest form keeps the use case open on a small screen" do
    get locations_path, params: { pane: "about" }
    assert_select "#nearest input[type=hidden][name=pane][value=about]", 1
    get locations_path
    assert_select "#nearest input[name=pane]", 0
  end

  test "GET /locations renders the use-case panel and the nearest sites" do
    get locations_path, params: { lat: 3.139, lon: 101.6869, limit: 2 }
    assert_response :success
    assert_select "#use-case pre code", minimum: 1
    assert_includes response.body, CGI.escapeHTML(Location.nearest_sql(lat: 3.139, lon: 101.6869, limit: 2))
    assert_operator css_select("#nearest tbody tr").size, :<=, 2
  end

  test "nearest and radius queries order by geodesic distance" do
    marker = "geo_#{SecureRandom.hex(4)}"
    # Three points on the equator in the Pacific, far from every other pin.
    near = Location.create!(id: "#{marker}_a", name: "#{marker} near", lat: 0.0, lon: -150.0)
    mid  = Location.create!(id: "#{marker}_b", name: "#{marker} mid",  lat: 0.0, lon: -149.0)
    far  = Location.create!(id: "#{marker}_c", name: "#{marker} far",  lat: 0.0, lon: -140.0)

    rows = Location.distance_rows(Location.nearest_sql(lat: 0.0, lon: -150.0, limit: 2))
    assert_equal [ near.id, mid.id ], rows.map { |r| r["id"] }
    assert_in_delta 0.0, rows.first["dist_m"], 1.0
    # One degree of longitude on the equator is about 111.2 km.
    assert_in_delta 111_200, rows.last["dist_m"], 1_500

    within = Location.distance_rows(Location.within_sql(lat: 0.0, lon: -150.0, meters: 200_000))
    assert_equal [ near.id, mid.id ], within.map { |r| r["id"] }

    get near_locations_path, params: { lat: 0.0, lon: -150.0, meters: 200_000 }
    assert_split detail: /2 sites within 200 km/
    assert_equal [ near.id, mid.id ], points.map { |point| point["id"] }
    assert_equal [ near, mid ].map { |site| location_path(site) }, css_select("#within tbody a").map { |a| a["href"] }
    assert_select "#detail .query-line code", text: Location.within_sql(lat: 0.0, lon: -150.0, meters: 200_000)
  ensure
    [ near, mid, far ].compact.each(&:destroy)
  end

  test "the map marks the point of the nearest query" do
    get locations_path, params: { lat: 3.139, lon: [ "101" ] }
    assert_response :success
    assert_select "#map[data-map-origin-value]", 1
    assert_equal 3.139, JSON.parse(css_select("#map").first["data-map-origin-value"]).first
  end

  test "out-of-range coordinates and an infinite radius are clamped" do
    get locations_path, params: { lat: 9999, lon: -9999 }
    assert_response :success
    assert_includes response.body, CGI.escapeHTML(Location.nearest_sql(lat: 90.0, lon: -180.0, limit: 3))

    get near_locations_path, params: { lat: -9999, lon: 9999, meters: "1e999" }
    assert_response :success
    assert_includes response.body, CGI.escapeHTML(Location.within_sql(lat: -90.0, lon: 180.0, meters: 40_000_000.0))
    refute_match(/Infinity/, response.body)
  end

  test "a row without a distance is left out, not shown as zero" do
    sql = "SELECT id, name, lat, lon, NULL AS dist_m FROM locations LIMIT 1"
    assert_empty Location.distance_rows(sql)
  end

  test "GET /locations/map is a legacy 301 redirect to /locations" do
    get map_locations_path
    assert_redirected_to locations_path
  end

  test "the radius map starts at New York with 5,000 km" do
    get near_locations_path
    assert_split detail: /within 5,000 km/
    assert_equal [ 40.7128, -74.006 ], JSON.parse(css_select("#map").first["data-map-origin-value"])
    assert_select "#map[data-map-meters-value='5000000.0']", 1
  end

  test "the list opens the radius map in the detail pane" do
    get locations_path
    assert_select "#list-pane > header a[data-turbo-frame=detail][href=?]", near_locations_path, text: "Radius map"
    assert_select "#list-pane [aria-current]", 0
    assert_select "#map[data-map-meters-value]", 0

    get near_locations_path, params: { lat: 40.7128, lon: -74.006, meters: 500_000 }
    assert_split detail: /Sites inside a service radius/
    assert_select "#list-pane [aria-current=page]", count: 1, text: "Radius map"
    assert_select "#sidebar a[aria-current=page]", count: 1, text: "Locations & Map"
    assert_select "#sidebar a[href=?]", near_locations_path, 0
    assert_select "#detail header[data-open] a[data-split-close=esc][href=?]", locations_path, 1
    assert_select "#map[data-map-meters-value='500000.0']", 1
    assert_equal [ 40.7128, -74.006 ], JSON.parse(css_select("#map").first["data-map-origin-value"])
    # The map controller fills this form on a click on the map.
    assert_select "#detail form#radius-form input" do
      assert_select "[name=lat][value='40.7128']", 1
      assert_select "[name=lon][value='-74.006']", 1
    end
  end

  test "a radius without a site says so" do
    get near_locations_path, params: { lat: -60.0, lon: -120.0, meters: 500 }
    assert_split detail: /0 sites within 500 m/
    assert_select "#within", text: /No site inside this radius/
    assert_empty points
  end
end
