require "application_system_test_case"

# Paths that each widget test file does not cover on its own.
class WidgetLifecycleTest < ApplicationSystemTestCase
  TILES = /tiles\.openfreemap\.org/
  CONSTRUCT = "new Proxy(value, { construct: (...args) => (window.built++, Reflect.construct(...args)) })".freeze
  # MapLibre is a module, with no global to wrap. A map it builds asks its
  # canvas for a WebGL context, so count those. The fetch ends before the
  # module runs, so a second import of it marks when the module has run.
  WEBGL = <<~JS.freeze
    const getContext = HTMLCanvasElement.prototype.getContext
    HTMLCanvasElement.prototype.getContext = function (kind, ...rest) {
      if (/webgl/.test(kind)) window.built++
      return getContext.call(this, kind, ...rest)
    }
    document.addEventListener("turbo:load", () => {
      const map = document.querySelector("#map")
      if (map) import(map.dataset.mapLibraryValue).then(() => setTimeout(() => { window.libraryRan = true }))
    }, { once: true })
  JS
  MAPLIBRE = "performance.getEntriesByType('resource').some((entry) => /\\/assets\\/maplibre-gl-(?!worker)[^/]*\\.js$/.test(entry.name))".freeze

  test "a heatmap removed before ApexCharts loads draws nothing" do
    assert_nothing_built "/elevation_grids", remove: "[data-controller=heatmap]", global: "ApexCharts", wrap: CONSTRUCT
  end

  test "a map removed before MapLibre loads draws nothing" do
    assert_nothing_built "/locations", remove: "#map", trap: WEBGL, fetched: MAPLIBRE, loaded: "window.libraryRan === true"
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
      "/locations" => [ "#map .maplibregl-canvas", 1 ], "/social_nodes/graph" => [ "#graph3d canvas", 1 ],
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
  # turbo:load, while its library is still on the way. A global library is
  # trapped as it loads, so its constructor counts builds. Pass trap,
  # fetched and loaded for a library without a global.
  def assert_nothing_built(path, remove:, global: nil, wrap: nil, trap: nil, loaded: "!!window[#{global.to_json}]", fetched: loaded)
    visit "/docs"
    browser = page.driver.browser
    browser.execute_cdp("Network.setCacheDisabled", cacheDisabled: true)
    browser.network_conditions = { offline: false, latency: 1500, download_throughput: -1, upload_throughput: -1 }
    execute_script(<<~JS)
      let library
      window.built = 0
      #{trap || "Object.defineProperty(window, #{global.to_json}, { configurable: true, get: () => library, set: (value) => { library = #{wrap} } })"}
      document.addEventListener("turbo:load", () => {
        if (location.pathname !== #{path.to_json}) return
        window.removedEarly = !(#{fetched})
        document.querySelector(#{remove.to_json}).remove()
      })
      Turbo.visit(#{path.to_json})
    JS
    page.document.synchronize(10) { raise Capybara::ExpectationNotMet if evaluate_script("window.removedEarly").nil? }
    assert evaluate_script("window.removedEarly"), "#{global || "the library"} loaded before the removal"
    page.document.synchronize(15) { raise Capybara::ExpectationNotMet unless evaluate_script(loaded) }
    sleep 0.5
    assert_equal 0, evaluate_script("window.built")
    assert_no_browser_errors(ignore: TILES)
  ensure
    browser&.delete_network_conditions
    browser&.execute_cdp("Network.setCacheDisabled", cacheDisabled: false)
  end
end
