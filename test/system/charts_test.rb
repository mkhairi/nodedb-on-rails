require "application_system_test_case"

class ChartsTest < ApplicationSystemTestCase
  CHART = ".apexcharts-canvas".freeze

  test "the metrics page draws three charts once, also after Back" do
    visit "/metrics"
    assert_selector CHART, count: 3
    leave_and_come_back
    assert_selector CHART, count: 3
    assert_no_browser_errors
  end

  test "leaving the metrics page stops the polling" do
    visit "/metrics"
    assert_selector CHART, count: 3
    find("#sidebar a[href='/docs']").click
    assert_current_path "/docs"
    sleep 0.5 # a request sent before the leave can still finish

    assert_equal 0, count_requests("/metrics/live") { sleep 3.5 }
    assert_no_browser_errors
  end

  test "a theme switch restyles the charts" do
    visit "/metrics"
    assert_selector CHART, count: 3
    before = find(".apexcharts-title-text", match: :first)[:fill]
    find("button[aria-label='Toggle dark mode']").click
    assert_no_selector ".apexcharts-title-text[fill='#{before}']"
    assert_no_browser_errors
  end

  test "a chart removed before ApexCharts loads draws nothing" do
    visit "/docs"
    browser = page.driver.browser
    browser.execute_cdp("Network.setCacheDisabled", cacheDisabled: true)
    browser.network_conditions = { offline: false, latency: 1500, download_throughput: -1, upload_throughput: -1 }
    # Remove the charts as soon as /metrics renders, while ApexCharts is still
    # on its way. Stimulus disconnects the controller, as on a page swap. The
    # setter counts the charts built once the library sets its global.
    execute_script(<<~JS)
      let library
      window.chartsBuilt = 0
      Object.defineProperty(window, "ApexCharts", {
        configurable: true,
        get: () => library,
        set: (value) => { library = new Proxy(value, { construct: (...args) => (window.chartsBuilt++, Reflect.construct(...args)) }) }
      })
      document.addEventListener("turbo:load", () => {
        if (location.pathname !== "/metrics") return
        window.removedEarly = !window.ApexCharts
        document.querySelector("[data-controller=live-chart]").remove()
      })
    JS
    find("#sidebar a[href='/metrics']").click
    page.document.synchronize(10) { raise Capybara::ExpectationNotMet if evaluate_script("window.removedEarly").nil? }
    assert evaluate_script("window.removedEarly"), "ApexCharts loaded before the removal"

    assert_equal 0, count_requests("/metrics/live") { sleep 2.5 }
    assert evaluate_script("!!window.ApexCharts"), "ApexCharts did not arrive after the removal"
    assert_equal 0, evaluate_script("window.chartsBuilt")
    assert_no_browser_errors
  ensure
    browser&.delete_network_conditions
    browser&.execute_cdp("Network.setCacheDisabled", cacheDisabled: false)
  end

  test "the elevation page draws one heatmap, also after Back" do
    visit "/elevation_grids"
    assert_selector "#heatmap-chart #{CHART}", count: 1
    leave_and_come_back
    assert_selector "#heatmap-chart #{CHART}", count: 1
    assert_no_browser_errors
  end

  private

  def leave_and_come_back
    path = current_path
    find("#sidebar a[href='/docs']").click
    assert_current_path "/docs"
    go_back
    assert_current_path path
  end
end
