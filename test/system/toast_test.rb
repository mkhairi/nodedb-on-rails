require "application_system_test_case"

class ToastTest < ApplicationSystemTestCase
  TOAST = "#toaster .toast".freeze
  ROW = "#list-pane a[data-turbo-frame=detail]".freeze
  CLOSE = "#{TOAST} button[aria-label='Close toast']".freeze

  # Saves the first article unchanged, so its split page opens with a toast.
  def open_article_with_toast
    visit "/articles"
    path = URI(first(ROW)[:href]).path
    visit "#{path}/edit"
    click_on "Save"
    assert_current_path path
    assert_selector TOAST, count: 1
    path
  end

  test "a notice shows as a success toast, then goes" do
    visit "/kv_sessions"
    click_on "Count a view"
    assert_selector "#{TOAST}[data-category=success] [role=status]", text: /Page view counted\. Total: \d+\./, count: 1
    assert_no_selector "main .alert", text: /Page view counted/
    assert_no_selector TOAST, wait: 6
    assert_no_browser_errors
  end

  test "an alert shows as an error toast" do
    visit "/elevation_grids"
    execute_script(<<~JS)
      const form = document.querySelector("form[action$='/elevation_grids/cell']")
      form.noValidate = true
      form.elements.lon.value = "999"
    JS
    click_on "Remove"
    # An error toast stays until closed.
    assert_selector "#{TOAST}[data-category=error][data-duration='-1'] [role=alert]", text: /Lon and lat must be whole numbers/
    find(CLOSE).click
    assert_no_selector TOAST
    assert_no_browser_errors
  end

  test "Back brings no old toast" do
    visit "/kv_sessions"
    click_on "Count a view"
    assert_selector TOAST, count: 1
    find("#sidebar a[href='/docs']").click
    assert_current_path "/docs"
    go_back
    assert_button "Count a view"
    assert_no_selector TOAST, wait: 0
    assert_no_browser_errors
  end

  # A pane click caches a copy of the page, toast included.
  test "Back after a pane click brings no old toast" do
    path = open_article_with_toast
    other = all(ROW).find { |row| URI(row[:href]).path != path }
    execute_script("window.loads = 0; addEventListener('turbo:load', () => window.loads++)")
    other.click
    page.document.synchronize(10) { raise Capybara::ExpectationNotMet unless evaluate_script("window.loads >= 1") }
    assert_selector TOAST, count: 1 # the pane swap keeps the live toast
    go_back
    assert_current_path path
    assert_selector "#{ROW}[aria-current=page][href^='#{path}']"
    assert_no_selector TOAST, wait: 0
    assert_no_browser_errors
  end

  test "Escape on a toast leaves the pane open" do
    path = open_article_with_toast
    find(CLOSE).send_keys(:escape)
    sleep 0.5
    assert_current_path path
    assert_no_browser_errors
  end
end
