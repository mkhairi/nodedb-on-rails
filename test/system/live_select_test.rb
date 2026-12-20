require "application_system_test_case"

class LiveSelectSystemTest < ApplicationSystemTestCase
  setup { LiveSelect.enabled = true }

  teardown do
    LiveSelect.enabled = false
    LiveSelect.stop
    Article.where(section: "live-system").destroy_all
  end

  test "an article written by another client appears in the open list" do
    visit articles_path
    assert_selector "turbo-cable-stream-source[connected]", visible: :all
    Timeout.timeout(5) { sleep 0.1 until LiveSelect.subscribed?(Article.table_name) }

    fill_in "Search title", with: "half typed"
    title = "Live #{SecureRandom.hex(4)}"
    Article.create!(title:, body: "b", section: "live-system")

    within("#list-pane") { assert_text title, wait: 10 }
    assert_selector "#live-articles", text: /INSERT/
    assert_field "Search title", with: "half typed"
  end

  test "the list drops the open article when another client deletes it" do
    article = Article.create!(title: "Live open #{SecureRandom.hex(4)}", body: "b", section: "live-system")
    visit article_path(article)
    assert_selector "turbo-cable-stream-source[connected]", visible: :all
    Timeout.timeout(5) { sleep 0.1 until LiveSelect.subscribed?(Article.table_name) }
    within("#list-pane") { assert_text article.title }

    article.destroy
    within("#list-pane") { assert_no_text article.title, wait: 10 }
    assert_selector "#live-articles", text: /DELETE/
  end
end
