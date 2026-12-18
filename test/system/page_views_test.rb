require "application_system_test_case"

# The list renders once per full load and a row click swaps only the pane, so
# the country links must follow the path open now.
class PageViewsTest < ApplicationSystemTestCase
  setup do
    @run   = SecureRandom.hex(4)
    @paths = %W[/sys-a-#{@run} /sys-b-#{@run}]
    @paths.each_with_index do |path, i|
      PageView.create!(id: "t_pv_#{@run}_#{i}", path: path, country: "US", device: "desktop", latency_ms: 10.0, bytes: 100)
    end
  end

  teardown { @paths.each_index { |i| PageView.where(id: "t_pv_#{@run}_#{i}").delete_all } }

  test "a country link keeps the path opened by a row click" do
    first, second = @paths
    visit "/page_views/paths#{first}"
    find("#list-pane a[href='/page_views/paths#{second}']").click
    assert_current_path "/page_views/paths#{second}"
    assert_selector "#detail h2", text: second

    find("#country-filter a", text: "US").click
    assert_current_path "/page_views/paths#{second}?country=US"
    assert_selector "#detail h2", text: second
    assert_selector "#detail", text: "US only"
    assert_no_browser_errors
  end
end
