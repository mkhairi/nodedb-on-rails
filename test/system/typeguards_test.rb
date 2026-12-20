require "application_system_test_case"

# Add a profile, then graduate the schemaless collection to strict.
class TypeguardsSystemTest < ApplicationSystemTestCase
  setup { TypeguardDemo.reset! }
  teardown { TypeguardDemo.reset! }

  test "add a profile and graduate the collection to strict" do
    visit typeguards_path
    within("#list-pane") { fill_in "email", with: "alice@example.com" }
    within("#list-pane") { fill_in "age", with: "30" }
    within("#list-pane") { click_button "Add" }
    within("#list-pane") { assert_text "alice@example.com" }

    click_button "Graduate to document_strict"
    within("#detail") do
      assert_text "Graduated to"
      assert_button "Reset to schemaless"
    end
  end
end
