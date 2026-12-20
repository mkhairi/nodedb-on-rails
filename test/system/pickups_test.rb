require "application_system_test_case"

class PickupsTest < ApplicationSystemTestCase
  TILES = /tiles\.openfreemap\.org/

  setup { Pickup.seed! unless Pickup.count == Pickup::TOTAL }

  test "three clicks on the map draw an area, and Search runs ST_Within on it" do
    visit "/pickups"
    hexes = JSON.parse(find("#area-map")["data-area-map-hexes-value"]).size
    assert_equal hexes, wait_for_map("map?.getSource('hexes')?.serialize()?.data?.features?.length")

    ring = Pickup::AREAS.fetch("Lower Manhattan")
    ring.first(3).each do |lng, lat|
      on_map("map.fire('click', { lngLat: { lng: #{lng}, lat: #{lat} }, point: { x: 0, y: 0 }, originalEvent: new MouseEvent('click') })")
    end
    assert_equal 3, map_value("draft.length")
    click_on "Search area"

    count = Pickup.search(ring)[:count]
    assert_selector "#area-summary", text: /#{count} pickups/
    assert_includes current_url, "area="
    assert_no_browser_errors(ignore: TILES)
  end

  private

  def map_value(name)
    evaluate_script("Stimulus.getControllerForElementAndIdentifier(document.getElementById('area-map'), 'area-map')?.#{name}")
  end

  def on_map(js)
    execute_script("const map = Stimulus.getControllerForElementAndIdentifier(document.getElementById('area-map'), 'area-map').map; #{js}")
  end

  # The source fills once the style loads, after the library import.
  def wait_for_map(name, timeout: 10)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    loop do
      value = map_value(name)
      return value if value || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.1
    end
  end
end
