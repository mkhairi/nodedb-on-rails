require "test_helper"

class PageViewsHelperTest < ActionView::TestCase
  test "a page path maps to its pane URL, and / to the bare paths URL" do
    assert_equal "/page_views/paths", page_pane_path("/")
    assert_equal "/page_views/paths/docs/intro.html", page_pane_path("/docs/intro.html")
    assert_equal "/page_views/paths/docs?country=MY", page_pane_path("/docs", country: "MY")
    assert_equal "/page_views/paths", page_pane_path(nil)
  end
end
