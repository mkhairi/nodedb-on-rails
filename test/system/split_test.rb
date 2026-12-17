require "application_system_test_case"

class SplitTest < ApplicationSystemTestCase
  ROW = "#list-pane a[data-turbo-frame=detail]".freeze

  test "a row opens in the pane and is marked current" do
    visit "/articles"
    row = first(ROW)
    path = URI(row[:href]).path
    row.click

    assert_selector "#{ROW}[aria-current=page]", count: 1
    assert_equal path, evaluate_script("new URL(document.querySelector('#{ROW}[aria-current=page]').href).pathname")
    assert_no_browser_errors
  end

  test "Escape closes the pane, but not from a text field" do
    visit "/articles"
    row = first(ROW)
    path = URI(row[:href]).path
    row.click
    assert_current_path path

    find("#list-pane input[type=search]").send_keys(:escape)
    sleep 0.5
    assert_current_path path

    execute_script("document.activeElement.blur()")
    page.driver.browser.action.send_keys(:escape).perform
    assert_current_path "/articles"
    assert_no_browser_errors
  end

  test "the divider stores its size and a reload keeps it" do
    visit "/articles"
    divider = find(".split > [role=separator]")
    divider.send_keys(:right)
    size = divider["aria-valuenow"]
    assert_equal size, evaluate_script("localStorage.getItem('nodedb-split')")

    visit "/articles"
    assert_equal size, evaluate_script("getComputedStyle(document.documentElement).getPropertyValue('--split-size').trim()")
    assert_equal size, find(".split > [role=separator]")["aria-valuenow"]
    assert_no_browser_errors
  end

  test "Back shows the divider size stored since the page was cached" do
    visit "/articles"
    find("#sidebar a[href='/posts']").click
    assert_current_path "/posts"
    divider = find(".split > [role=separator]")
    2.times { divider.send_keys(:right) }
    size = divider["aria-valuenow"]

    go_back
    assert_current_path "/articles"
    assert_selector ".split > [role=separator][aria-valuenow='#{size}']"
    assert_no_browser_errors
  end
end
