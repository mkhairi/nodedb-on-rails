require "application_system_test_case"

# Paths that each widget test file does not cover on its own.
class WidgetLifecycleTest < ApplicationSystemTestCase
  TILES = /server\.arcgisonline\.com/
  CONSTRUCT = "new Proxy(value, { construct: (...args) => (window.built++, Reflect.construct(...args)) })".freeze
  LEAFLET_MAP = "new Proxy(value, { get: (target, key) => key === 'map' ? (...args) => (window.built++, target.map(...args)) : target[key] })".freeze

  test "a heatmap removed before ApexCharts loads draws nothing" do
    assert_nothing_built "/elevation_grids", remove: "[data-controller=heatmap]", global: "ApexCharts", wrap: CONSTRUCT
  end

  test "a map removed before Leaflet loads draws nothing" do
    assert_nothing_built "/locations", remove: "#map", global: "L", wrap: LEAFLET_MAP
  end

  test "a vector space removed before the 3D library loads draws nothing" do
    assert_nothing_built "/embeddings", remove: "[data-controller=vector-space]", global: "ForceGraph3D", wrap: CONSTRUCT
  end

  # A visit to a cached page renders the snapshot as a preview, then the
  # response. Each widget connects on the preview, disconnects when the
  # response renders, and connects again.
  test "a widget page shown first as a preview draws again from the response" do
    browser = page.driver.browser
    { "/metrics/gauges" => [ ".apexcharts-canvas", 3 ], "/elevation_grids" => [ ".apexcharts-canvas", 1 ],
      "/locations" => [ ".leaflet-map-pane", 1 ], "/social_nodes/graph" => [ "#graph3d canvas", 1 ],
      "/embeddings" => [ "#vector3d canvas", 1 ], "/order_feed" => [ "#feed-status", 1, "Last update" ] }.each do |path, (selector, count, text)|
      visit path
      assert_selector selector, count: count, wait: 10
      execute_script(<<~JS)
        window.previewed = false
        document.addEventListener("turbo:render", () => { if (document.documentElement.hasAttribute("data-turbo-preview")) window.previewed = true })
      JS
      find("#sidebar a[href='/docs']").click
      assert_current_path "/docs"
      # A response faster than one frame cancels the preview, so slow it.
      browser.network_conditions = { offline: false, latency: 300, download_throughput: -1, upload_throughput: -1 }
      execute_script(<<~JS)
        window.loaded = false
        document.addEventListener("turbo:load", () => { window.loaded = true }, { once: true })
        Turbo.visit(#{path.to_json})
      JS
      assert_current_path path
      # turbo:load follows the render of the response.
      page.document.synchronize(10) { raise Capybara::ExpectationNotMet unless evaluate_script("window.previewed && window.loaded") }
      browser.delete_network_conditions
      assert_selector selector, **{ count: count, text: text, wait: 10 }.compact
      assert_no_browser_errors(ignore: TILES)
    end
  ensure
    browser&.delete_network_conditions
  end

  private

  # Visits path through Turbo with 1500 ms latency and removes the widget at
  # turbo:load, while its library is still on the way. The setter on the
  # library global wraps it, so window.built counts the widgets built.
  def assert_nothing_built(path, remove:, global:, wrap:)
    visit "/docs"
    browser = page.driver.browser
    browser.execute_cdp("Network.setCacheDisabled", cacheDisabled: true)
    browser.network_conditions = { offline: false, latency: 1500, download_throughput: -1, upload_throughput: -1 }
    execute_script(<<~JS)
      let library
      window.built = 0
      Object.defineProperty(window, #{global.to_json}, { configurable: true, get: () => library, set: (value) => { library = #{wrap} } })
      document.addEventListener("turbo:load", () => {
        if (location.pathname !== #{path.to_json}) return
        window.removedEarly = !window[#{global.to_json}]
        document.querySelector(#{remove.to_json}).remove()
      })
      Turbo.visit(#{path.to_json})
    JS
    page.document.synchronize(10) { raise Capybara::ExpectationNotMet if evaluate_script("window.removedEarly").nil? }
    assert evaluate_script("window.removedEarly"), "#{global} loaded before the removal"
    page.document.synchronize(15) { raise Capybara::ExpectationNotMet unless evaluate_script("!!window[#{global.to_json}]") }
    sleep 0.5
    assert_equal 0, evaluate_script("window.built")
    assert_no_browser_errors(ignore: TILES)
  ensure
    browser&.delete_network_conditions
    browser&.execute_cdp("Network.setCacheDisabled", cacheDisabled: false)
  end
end
