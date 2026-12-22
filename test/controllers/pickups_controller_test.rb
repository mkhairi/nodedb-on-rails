require "test_helper"

# The spatial heat map: H3 cells on the map and in the list, and a drawn
# or preset area searched with ST_Within.
class PickupsControllerTest < ActionDispatch::IntegrationTest
  setup do
    skip_if_daemon_down!
    Pickup.seed! unless Pickup.count == Pickup::TOTAL
  end

  test "GET /pickups seeds the collection on first visit when it is empty" do
    ActiveRecord::Base.connection.execute("TRUNCATE pickups")
    assert_equal 0, Pickup.count
    get pickups_path
    assert_response :success
    assert_equal Pickup::TOTAL, Pickup.count
    assert_select "#list-pane tbody tr", minimum: 1
  end

  test "GET /pickups renders the H3 cells on the map and in the list" do
    get pickups_path
    assert_response :success
    assert_split detail: /Use case/
    cells = Pickup.heat(Pickup::DEFAULT_RESOLUTION)
    hexes = JSON.parse(css_select("#area-map").first["data-area-map-hexes-value"])
    assert_equal cells.size, hexes.size
    assert_equal cells.map { |cell| cell[:hex] }.sort, hexes.map { |hex| hex["hex"] }.sort
    assert_select "#list-pane tbody tr", [ cells.size, Pickup::LIST_LIMIT ].min
    assert_select "#list-pane .query-line code", text: /h3_latlngtocell\(ST_Y\(geom\), ST_X\(geom\), 8\)/
    assert_select "#use-case pre code", text: /GEOMETRY SPATIAL_INDEX/
  end

  test "a preset area runs ST_Within and shows the count, the pickups and the plan" do
    name, ring = Pickup::AREAS.first
    found = Pickup.search(ring)
    get pickups_path(area: Pickup.area_param(ring))
    assert_response :success
    assert_select "#area-summary", text: /#{found[:count]} pickups/
    assert_select "#list-pane tbody tr", [ found[:count], Pickup::LIST_LIMIT ].min
    assert_select "#list-pane .query-line code", text: /ST_Within\(geom, ST_GeomFromText\('POLYGON/
    assert_select "#area-plan", text: /Spatial\(Scan/
    assert_equal ring, JSON.parse(css_select("#area-map").first["data-area-map-ring-value"])
    assert_select "a[aria-current=true]", text: name
  end

  test "the resolution picks the H3 cell size, and an unknown one falls back" do
    get pickups_path(res: 9)
    fine = JSON.parse(css_select("#area-map").first["data-area-map-hexes-value"]).size
    assert_equal Pickup.heat(9).size, fine
    get pickups_path(res: 3)
    assert_select "#list-pane .query-line code", text: /, 8\)/
  end

  test "an area that is not a polygon shows why, and the map still renders" do
    get pickups_path(area: "-74 40.7,1 2')) OR 1=1")
    assert_response :success
    assert_select "#use-case [role=alert]", text: /Each corner/
    assert_select "#area-map"
  end

  test "a param sent as an array or a hash falls back, not a 500" do
    get pickups_path, params: { res: [ 9 ], area: { x: 1 } }
    assert_response :success
    assert_select "#list-pane .query-line code", text: /, 8\)/
    assert_select "#area-summary", count: 0
  end

  test "a ring that crosses itself shows the server's error" do
    get pickups_path(area: "-74.0 40.74,-73.97 40.76,-73.97 40.74,-74.0 40.76")
    assert_response :success
    assert_select "#use-case [role=alert]", text: /ring crosses itself/
  end
end
