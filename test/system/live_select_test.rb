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

    title = "Live #{SecureRandom.hex(4)}"
    Article.create!(title:, body: "b", section: "live-system")

    within("#list-pane") { assert_text title, wait: 10 }
    assert_selector "#live-articles", text: /INSERT/
  end
end
