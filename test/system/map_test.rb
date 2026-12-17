require "application_system_test_case"

class MapTest < ApplicationSystemTestCase
  TILES = /tile\.openstreetmap\.org/

  test "the map draws a marker per site, also after Back" do
    visit "/locations"
    sites = JSON.parse(find("#map")["data-map-points-value"]).size
    assert_operator sites, :>, 0
    assert_selector ".leaflet-marker-icon", count: sites
    icon = ActionController::Base.helpers.asset_path("images/marker-icon.png")
    assert_equal icon, URI(first(".leaflet-marker-icon")[:src]).path

    find("#sidebar a[href='/docs']").click
    assert_current_path "/docs"
    go_back
    assert_current_path "/locations"
    assert_selector ".leaflet-container", count: 1
    assert_selector ".leaflet-marker-icon", count: sites
    assert_no_browser_errors(ignore: TILES)
  end

  test "a click on the new site map writes the place into the form" do
    visit "/locations/new"
    assert_selector "#map .leaflet-marker-icon", count: 1
    find("#map").click(x: 150, y: 150)
    assert_field "location[lat]", with: /\A-?\d+\.\d{6}\z/
    assert_field "location[lon]", with: /\A-?\d+\.\d{6}\z/
    assert_no_browser_errors(ignore: TILES)
  end
end
