require "application_system_test_case"

# Flip the toolbar user and watch the same list show different rows.
class RlsSystemTest < ApplicationSystemTestCase
  test "switching the user in the toolbar changes the visible rows" do
    visit rls_path
    within("#list-pane") do
      assert_text "Alice's private draft"
      assert_no_text "Bob keeps his own list"
    end

    click_link "Bob"
    within("#list-pane") do
      assert_text "Bob keeps his own list"
      assert_no_text "Alice's private draft"
    end

    click_link "App"
    within("#list-pane") do
      assert_text "Alice's private draft"
      assert_text "Bob keeps his own list"
    end
  end
end
