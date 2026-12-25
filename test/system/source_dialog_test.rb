require "application_system_test_case"

class SourceDialogTest < ApplicationSystemTestCase
  test "Code opens over the open record, loads once, and Escape closes only the dialog" do
    visit "/articles"
    row = first("#list-pane a[data-turbo-frame=detail]")
    path = URI(row[:href]).path
    row.click
    assert_current_path path

    sleep 0.5 # a frame that is not lazy loads by now
    assert_no_selector "#source pre", visible: :all
    assert_equal 0, evaluate_script("performance.getEntriesByType('resource').filter((entry) => /highlight-ruby/.test(entry.name)).length")

    click_button "Code"
    assert_selector "#source-dialog summary", count: 4
    assert_selector "#source-dialog span.hljs-keyword", text: "class"
    assert_operator evaluate_script("document.querySelector('#source-dialog > div').clientWidth"), :>, 800
    assert_current_path path

    page.driver.browser.action.send_keys(:escape).perform
    assert_no_selector "#source-dialog"
    assert_current_path path
    requests = count_requests("/source") do
      click_button "Code"
      assert_selector "#source-dialog span.hljs-keyword"
      sleep 0.5 # a second load starts by now
    end
    assert_equal 0, requests
    assert_no_browser_errors
  end

  test "Back shows the page with the dialog closed, and it opens again" do
    visit "/pickups"
    click_button "Code"
    assert_selector "#source-dialog span.hljs-keyword"
    execute_script("Turbo.visit('/docs')")
    assert_current_path "/docs"
    page.go_back
    assert_current_path "/pickups"
    assert_no_selector "#source-dialog"
    click_button "Code"
    assert evaluate_script("document.querySelector('#source-dialog').matches(':modal')")
    assert_selector "#source-dialog span.hljs-keyword"
    assert_no_browser_errors
  end

  test "a press outside closes the dialog, but text selected past its edge does not" do
    visit "/pickups"
    click_button "Code"
    code = find("#source-dialog code span", match: :first)
    mouse = page.driver.browser.action
    mouse.click_and_hold(code.native).move_to_location(5, 5).release.perform
    assert_selector "#source-dialog[open]"
    mouse.move_to_location(5, 5).click.perform
    assert_no_selector "#source-dialog"
  end

  test "docs colors its Ruby, SQL and shell blocks, also after Back" do
    visit "/docs"
    assert_docs_colored
    execute_script("Turbo.visit('/server_info')")
    assert_current_path "/server_info"
    page.go_back
    assert_current_path "/docs"
    assert_docs_colored
    assert_no_browser_errors
  end

  test "every demo colors its SQL, and a query plan stays plain" do
    paths = %w[/articles /posts /locations /social_nodes /metrics /page_views /elevation_grids /embeddings /sparse_docs
               /crdt_notes /order_feed /kv_sessions /stored_files /audit_logs /valid_time /tenants /rls /typeguards
               /procedures /pickups /topics]
    paths.each do |path|
      visit path
      assert_selector "#use-case code.language-sql span.hljs-keyword", minimum: 1
      assert_selector ".query-line .language-sql[data-highlighted]", minimum: 1
      assert_no_selector "[class*=language-]:not([data-highlighted])", visible: :all
    end
    visit "/pickups?area=#{Pickup.area_param(Pickup::AREAS.values.first)}"
    assert_selector "#use-case span.hljs-keyword", minimum: 1
    assert_no_selector "#area-plan span"
    assert_no_browser_errors(ignore: /openfreemap/)
  end

  test "Use case brings its colors into the pane beside the list" do
    visit "/articles"
    row = first("#list-pane a[data-turbo-frame=detail]")
    path = URI(row[:href]).path
    row.click
    assert_current_path path
    click_link "Use case"
    assert_selector "#use-case code.language-sql span.hljs-keyword", minimum: 1
    assert_no_browser_errors
  end

  # The feed morphs its rows and their query line every 2 s.
  test "a live update keeps the colors, and colors changed SQL" do
    visit "/order_feed"
    assert_selector "#orders .query-line span.hljs-keyword", minimum: 1
    morph = ->(sql) { <<~JS }
      (() => {
        const copy = document.querySelector("#orders").cloneNode(true)
        copy.querySelectorAll(".query-line .language-sql").forEach((code) => {
          code.className = code.className.replace(" hljs", "")
          code.removeAttribute("data-highlighted")
          code.textContent = #{sql.to_json} || code.textContent
        })
        window.firstToken = document.querySelector("#orders .query-line .hljs-keyword")
        Turbo.renderStreamMessage(`<turbo-stream action="update" method="morph" target="orders"><template>${copy.innerHTML}</template></turbo-stream>`)
      })()
    JS
    execute_script(morph.(nil))
    sleep 0.5
    assert evaluate_script("window.firstToken.isConnected"), "the same SQL was colored again"

    execute_script(morph.("SELECT 42 AS changed"))
    assert_selector "#orders .query-line .language-sql span.hljs-number", text: "42"
    assert_no_browser_errors
  end

  test "the dialog and the busiest top bar fit a phone" do
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 375, height: 800, deviceScaleFactor: 1, mobile: false)
    visit "/rls"
    click_button "Code"
    assert_selector "#source-dialog span.hljs-keyword"
    assert_operator evaluate_script("document.documentElement.scrollWidth"), :<=, 375
    box = evaluate_script("(({ left, right }) => [left, right])(document.querySelector('#source-dialog > div').getBoundingClientRect())")
    assert_operator box.first, :>=, 0
    assert_operator box.last, :<=, 375
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  private

  def assert_docs_colored
    assert_no_selector "pre code:not([data-highlighted])"
    %w[ruby sql bash].each { |name| assert_selector "code.language-#{name} span[class^=hljs-]", minimum: 1 }
  end
end
