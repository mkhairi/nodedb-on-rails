require "application_system_test_case"

class ListPagesSystemTest < ApplicationSystemTestCase
  SCROLL = "document.querySelector('#list-pane .overflow-y-auto').scrollTo(0, 1e6)".freeze
  ROWS   = "#list-pane a[data-turbo-frame=detail]".freeze

  setup do
    now = 40.times.map { |i| { id: "t_pg_#{i}", title: format("zz page %02d", i), body: "b", section: "list-pages", status: "draft" } }
    Article.insert_all!(now)
    @limit = ApplicationController.list_limit
    ApplicationController.list_limit = 15
  end

  teardown do
    ApplicationController.list_limit = @limit
    LiveSelect.enabled = false
    LiveSelect.stop
    40.times { |i| Article.where(id: "t_pg_#{i}").delete_all }
  end

  test "a scroll to the end loads the next page, up to the last row" do
    visit articles_path(section: "list-pages")
    assert_selector ROWS, count: 15
    execute_script SCROLL
    assert_selector ROWS, count: 30
    execute_script SCROLL
    assert_selector ROWS, count: 40
    assert_no_selector "#list-pane turbo-frame[loading=lazy]:not([complete])"

    # A row of a later page opens beside the list, and the list stays.
    find(ROWS, text: "zz page 35").click
    assert_selector "#detail", text: "zz page 35"
    assert_selector ROWS, count: 40
    assert_selector "#{ROWS}[aria-current=page]", text: "zz page 35", count: 1
  end

  test "a row of a later page is marked when its page loads" do
    visit article_path("t_pg_20", section: "list-pages")
    assert_selector ROWS, count: 15
    execute_script SCROLL
    assert_selector "#{ROWS}[aria-current=page]", text: "zz page 20", count: 1
  end

  test "a live change keeps the loaded rows and the scroll position" do
    LiveSelect.enabled = true
    visit articles_path(section: "list-pages")
    assert_selector "turbo-cable-stream-source[connected]", visible: :all
    Timeout.timeout(5) { sleep 0.1 until LiveSelect.subscribed?(Article.table_name) }
    execute_script SCROLL
    assert_selector ROWS, count: 30
    top = "document.querySelector('#list-pane .overflow-y-auto').scrollTop"
    before = evaluate_script(top)

    Article.find("t_pg_20").update!(title: "zz page 20 live")
    assert_selector ROWS, text: "zz page 20 live", wait: 10
    assert_operator all(ROWS).size, :>=, 30
    assert_in_delta before, evaluate_script(top), 120
  end
end
