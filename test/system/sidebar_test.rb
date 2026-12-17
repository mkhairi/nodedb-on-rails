require "application_system_test_case"

class SidebarTest < ApplicationSystemTestCase
  TOGGLE = "main header button[aria-controls=sidebar]".freeze

  test "the toggle collapses the sidebar and a reload keeps it" do
    visit "/docs"
    find(TOGGLE).click
    assert_selector "html.sidebar-mini"
    assert_selector "#{TOGGLE}[aria-expanded=false]"

    visit current_url
    assert_selector "html.sidebar-mini"
    assert_selector "#{TOGGLE}[aria-expanded=false]"

    find("#sidebar a[href='/posts']").click
    assert_current_path "/posts"
    assert_selector "#{TOGGLE}[aria-expanded=false]"

    find(TOGGLE).click
    assert_no_selector "html.sidebar-mini"
    assert_no_browser_errors
  end

  test "below 48rem the toggle opens the drawer" do
    page.current_window.resize_to(390, 844)
    visit "/docs"
    find(TOGGLE).click
    assert_selector "#sidebar[aria-hidden=false]", visible: :all
    assert_no_selector "html.sidebar-mini"
    assert_no_browser_errors
  ensure
    page.current_window.resize_to(1440, 900)
  end

  test "a choice in a second window reaches the first" do
    visit "/docs"
    other = open_new_window
    within_window(other) do
      visit "/docs"
      find(TOGGLE).click
    end
    assert_selector "html.sidebar-mini"
    assert_selector "#{TOGGLE}[aria-expanded=false]"
    assert_no_browser_errors
  ensure
    other&.close
  end
end
