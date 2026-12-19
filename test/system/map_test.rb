require "application_system_test_case"

class MapTest < ApplicationSystemTestCase
  TILES = /server\.arcgisonline\.com/

  test "the map draws a marker per site, also after Back" do
    visit "/locations"
    sites = JSON.parse(find("#map")["data-map-points-value"]).size
    assert_operator sites, :>, 0
    assert_selector ".leaflet-marker-icon.map-dot", count: sites

    find("#sidebar a[href='/docs']").click
    assert_current_path "/docs"
    go_back
    assert_current_path "/locations"
    assert_selector ".leaflet-map-pane", count: 1
    assert_selector ".leaflet-marker-icon", count: sites
    assert evaluate_script("'_leaflet_id' in document.getElementById('map')"), "no live map after Back"
    assert_no_browser_errors(ignore: TILES)
  end

  test "a site opens in the pane with one Leaflet and the other markers dimmed" do
    visit "/locations"
    points = JSON.parse(find("#map")["data-map-points-value"])
    assert_selector ".leaflet-marker-icon", count: points.size
    find("#list-pane a[href='/locations/#{points.first["id"]}']").click
    assert_selector "#map[data-map-focus-value='#{points.first["id"]}']"
    assert_selector ".leaflet-map-pane", count: 1
    # The map zooms to the site, so the other markers sit outside its edge.
    assert_selector ".leaflet-marker-icon", count: points.size, visible: :all
    assert_selector ".leaflet-marker-icon[style*='opacity: 0.5']", count: points.size - 1, visible: :all
    assert_selector ".leaflet-marker-icon.map-dot-focus", count: 1, visible: :all
    assert_selector "script[src*='/assets/leaflet-']", count: 1, visible: :all
    assert_no_browser_errors(ignore: TILES)
  end

  # The frame click caches the page with the map still drawn, so Back brings
  # a copy of the old Leaflet panes.
  test "Back after a site opens in the pane shows one map" do
    visit "/locations"
    points = JSON.parse(find("#map")["data-map-points-value"])
    assert_selector ".leaflet-marker-icon", count: points.size
    execute_script("window.loads = 0; document.addEventListener('turbo:load', () => window.loads++)")
    find("#list-pane a[href='/locations/#{points.first["id"]}']").click
    assert_selector "#map[data-map-focus-value]"
    # Back before Turbo ends the pane visit only changes the URL. Wait for it.
    page.document.synchronize(10) { raise Capybara::ExpectationNotMet unless evaluate_script("window.loads") >= 1 }
    go_back
    assert_current_path "/locations"
    assert_no_selector "#map[data-map-focus-value]"
    assert_selector ".leaflet-map-pane", count: 1
    assert_selector ".leaflet-marker-icon", count: points.size
    assert evaluate_script("'_leaflet_id' in document.getElementById('map')"), "no live map after Back"
    assert_no_browser_errors(ignore: TILES)
  end

  # A light grey basemap in the light theme and a dark grey one in the dark
  # theme, after mapcn. A theme change swaps the tiles in place.
  test "the map draws grey canvas tiles that follow the theme" do
    visit "/locations"
    assert_selector "#map .leaflet-tile-pane img.leaflet-tile[src*='/World_Light_Gray_Base/']", visible: :all, minimum: 1
    assert_selector "#map .leaflet-control-attribution", text: /Esri.*OpenStreetMap/
    execute_script("nodedbTheme.toggle()")
    assert_selector "#map .leaflet-tile-pane img.leaflet-tile[src*='/World_Dark_Gray_Base/']", visible: :all, minimum: 1
    assert_no_selector "#map .leaflet-tile-pane img.leaflet-tile[src*='/World_Light_Gray_Base/']", visible: :all
    execute_script("nodedbTheme.toggle()")
    assert_selector "#map .leaflet-tile-pane img.leaflet-tile[src*='/World_Light_Gray_Base/']", visible: :all, minimum: 1
    assert_no_browser_errors(ignore: TILES)
  end

  test "the radius map draws its zone in the page colour, dashed" do
    visit "/locations/near"
    assert_selector "#map path.map-zone", visible: :all, count: 1
    zone = evaluate_script(<<~JS)
      (() => {
        const style = getComputedStyle(document.querySelector("#map path.map-zone"))
        const probe = document.createElement("span")
        probe.style.color = "var(--foreground)"
        document.body.append(probe)
        const foreground = getComputedStyle(probe).color
        probe.remove()
        return [style.stroke === foreground, style.strokeDasharray]
      })()
    JS
    assert_equal true, zone.first, "the zone takes the foreground colour"
    assert_match(/\A\d/, zone.last, "the zone outline is dashed")
    assert_no_browser_errors(ignore: TILES)
  end

  test "a click on the new site map writes the place into the form" do
    visit "/locations/new"
    assert_selector "#map .leaflet-marker-icon.map-dot.map-dot-focus[role=button][title='new site']", count: 1
    find("#map").click(x: 60, y: 60)
    assert_field "location[lat]", with: /\A-?\d+\.\d{6}\z/
    assert_field "location[lon]", with: /\A-?\d+\.\d{6}\z/
    assert_no_browser_errors(ignore: TILES)
  end
end
