require "test_helper"

# The lazy frames of the list panes. The seed lists are short, so a small limit
# gives them pages.
class ListPagesTest < ActionDispatch::IntegrationTest
  setup do
    skip_if_daemon_down!
    @limit = ApplicationController.list_limit
  end

  teardown { ApplicationController.list_limit = @limit }

  LISTS = %w[
    /articles /posts /locations /social_nodes /embeddings /sparse_docs /crdt_notes /kv_sessions
    /audit_logs /stored_files /rls?as=app /typeguards /procedures /valid_time
  ].freeze

  LISTS.each do |path|
    test "the pages of #{path} hold every row once, in the order of the whole list" do
      get path
      assert_select "#list-pane turbo-frame", 0
      whole = rows

      ApplicationController.list_limit = 2
      get path
      assert_equal whole.first(2), rows
      assert_equal whole, rows + pages
    end
  end

  test "a page keeps the filter of the list" do
    ApplicationController.list_limit = 1
    get articles_path(status: "published")
    assert_equal Article.where(status: "published").count, 1 + pages.size
  end

  test "a page past the end is an empty frame, and a page number alone changes nothing" do
    get articles_path(page: 999), headers: { "Turbo-Frame" => "list-page-999" }
    assert_response :success
    assert_equal %(<turbo-frame id="list-page-999"></turbo-frame>), response.body.strip.lines.grep_v(/\A\s*\z/).join.gsub(/>\s+</, "><")

    get articles_path(page: 999)
    assert_operator rows.size, :>, 0
  end

  test "a live refresh holds as many rows as the reader loaded" do
    ApplicationController.list_limit = 2
    get articles_path, headers: { "X-List-Rows" => "5" }
    assert_equal 6, rows.size
    assert_select "#list-pane turbo-frame#list-page-4[loading=lazy]", 1
  end

  test "a ranked search is one page" do
    ApplicationController.list_limit = 1
    get posts_path(q: "index")
    assert_operator rows.size, :>, 1
    assert_select "#list-pane turbo-frame", 0
  end

  private

  # The scrolling part of the pane, or the frame of one page.
  def rows(root = css_select("#list-pane .overflow-y-auto.flex-1").first)
    root.element_children.reject { |node| node.name == "turbo-frame" }.map { |node| [ node["href"], node.text.squish ] }
  end

  # Follows the lazy frames to the last page.
  def pages
    found = []
    while (frame = css_select("turbo-frame[id^=list-page-][loading=lazy]").first)
      assert_operator found.size, :<, 1_000
      get frame["src"], headers: { "Turbo-Frame" => frame["id"] }
      assert_response :success
      found += rows(css_select("turbo-frame##{frame["id"]}").first)
    end
    found
  end
end
