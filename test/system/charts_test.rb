require "application_system_test_case"

class ChartsTest < ApplicationSystemTestCase
  CHART = ".apexcharts-canvas".freeze

  test "the gauges pane draws three charts once, also after Back" do
    visit "/metrics/gauges"
    assert_selector CHART, count: 3
    leave_and_come_back
    assert_selector CHART, count: 3
    assert_no_browser_errors
  end

  test "leaving the gauges pane stops the polling" do
    visit "/metrics/gauges"
    assert_selector CHART, count: 3
    # A fetch with an aborted signal sends no request, so count the calls too.
    execute_script(<<~JS)
      const fetch = window.fetch
      window.liveTicks = 0
      window.fetch = (...args) => { if (String(args[0]).includes("/metrics/live")) window.liveTicks++; return fetch(...args) }
    JS
    find("#sidebar a[href='/docs']").click
    assert_current_path "/docs"
    sleep 0.5 # a request sent before the leave can still finish
    execute_script("window.liveTicks = 0")

    assert_equal 0, count_requests("/metrics/live") { sleep 3.5 }
    assert_equal 0, evaluate_script("window.liveTicks")
    assert_no_browser_errors
  end

  test "a host opened from the gauges pane swaps the pane and stops the polling" do
    visit "/metrics/gauges"
    assert_selector CHART, count: 3
    # An aborted fetch sends no request, so count the calls too.
    execute_script(<<~JS)
      const fetch = window.fetch
      window.liveTicks = 0
      window.fetch = (...args) => { if (String(args[0]).includes("/metrics/live")) window.liveTicks++; return fetch(...args) }
    JS
    find("#list-pane a[href='/metrics/web-01']").click
    assert_current_path "/metrics/web-01"
    assert_selector "#list-pane a[href='/metrics/web-01'][aria-current=page]"
    assert_selector "#detail svg[role=img]", count: 1
    assert_no_selector CHART
    sleep 0.5 # a request sent before the swap can still finish
    execute_script("window.liveTicks = 0")

    assert_equal 0, count_requests("/metrics/live") { sleep 3.5 }
    assert_equal 0, evaluate_script("window.liveTicks")
    assert_no_browser_errors
  end

  test "a theme switch restyles the charts" do
    visit "/metrics/gauges"
    assert_selector CHART, count: 3
    before = page.document.synchronize do
      evaluate_script("document.querySelector('.apexcharts-title-text')?.getAttribute('fill')").presence ||
        raise(Capybara::ExpectationNotMet, "no chart title fill")
    end
    assert before.present?
    find("button[aria-label='Toggle dark mode']").click
    assert_selector ".apexcharts-title-text:not([fill='#{before}'])", count: 3
    assert_no_browser_errors
  end

  test "a theme switch restyles the heatmap" do
    visit "/elevation_grids"
    assert_selector CHART, count: 1
    before = find(".apexcharts-xaxis-title-text")[:fill]
    assert before.present?
    find("button[aria-label='Toggle dark mode']").click
    assert_selector ".apexcharts-xaxis-title-text:not([fill='#{before}'])", count: 1
    assert_no_browser_errors
  end

  test "a chart removed before ApexCharts loads draws nothing" do
    visit "/metrics"
    browser = page.driver.browser
    browser.execute_cdp("Network.setCacheDisabled", cacheDisabled: true)
    browser.network_conditions = { offline: false, latency: 1500, download_throughput: -1, upload_throughput: -1 }
    # Remove the charts as soon as the gauges pane renders, while ApexCharts is
    # still on its way. Stimulus disconnects the controller, as on a pane swap.
    # The setter counts the charts built once the library sets its global.
    execute_script(<<~JS)
      let library
      window.chartsBuilt = 0
      Object.defineProperty(window, "ApexCharts", {
        configurable: true,
        get: () => library,
        set: (value) => { library = new Proxy(value, { construct: (...args) => (window.chartsBuilt++, Reflect.construct(...args)) }) }
      })
      document.addEventListener("turbo:frame-load", () => {
        const charts = document.querySelector("[data-controller=live-chart]")
        if (!charts) return
        window.removedEarly = !window.ApexCharts
        charts.remove()
      })
    JS
    find("#list-pane a[href='/metrics/gauges']").click
    page.document.synchronize(10) { raise Capybara::ExpectationNotMet if evaluate_script("window.removedEarly").nil? }
    assert evaluate_script("window.removedEarly"), "ApexCharts loaded before the removal"

    polls = count_requests("/metrics/live") do
      page.document.synchronize(10) { raise Capybara::ExpectationNotMet unless evaluate_script("!!window.ApexCharts") }
      sleep 0.5
    end
    assert_equal 0, polls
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
