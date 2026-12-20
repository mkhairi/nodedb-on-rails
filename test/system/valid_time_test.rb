require "application_system_test_case"

# Move the valid-time date and watch a future-effective plan appear.
class ValidTimeSystemTest < ApplicationSystemTestCase
  setup { ValidTimeDemo.reset! }
  teardown { ValidTimeDemo.reset! }

  test "a future date reveals the future-effective plan in the list" do
    visit valid_time_path
    within("#list-pane") do
      assert_text "Starter"
      assert_no_text "Enterprise"
    end

    within("#list-pane") do
      fill_in "In effect on", with: (Date.current + 60).iso8601
      click_button "Go"
    end
    within("#list-pane") { assert_text "Enterprise" }
  end
end
