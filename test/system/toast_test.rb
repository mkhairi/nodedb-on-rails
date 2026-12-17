require "application_system_test_case"

class ToastTest < ApplicationSystemTestCase
  TOAST = "#toaster .toast".freeze

  test "a notice shows as a success toast, then goes" do
    visit "/kv_sessions"
    click_on "Count a view"
    assert_selector "#{TOAST}[data-category=success] [role=status]", text: /Page view counted\. Total: \d+\./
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
    assert_selector "#{TOAST}[data-category=error] [role=alert]", text: /Lon and lat must be whole numbers/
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
end
