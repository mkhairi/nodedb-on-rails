require "test_helper"

# Valid-time demo: the bitemporal rate_plans collection read AS OF VALID
# TIME (effective date) and AS OF SYSTEM TIME (as recorded). Each test
# starts from a freshly seeded collection.
class ValidTimesControllerTest < ActionDispatch::IntegrationTest
  setup do
    skip_if_daemon_down!
    ValidTimeDemo.reset!
  end

  # dev and test share the default database; keep the seed deterministic.
  teardown { ValidTimeDemo.reset! if native? ? nodedb_native_up? : nodedb_pgwire_up? }

  test "GET /valid_time renders the split with the use-case panel and date control" do
    get valid_time_path
    assert_response :success
    assert_split detail: /Use case/
    assert_select "#list-pane form input[type=date][name=valid]"
    assert_select "#use-case table th", text: /effective/
  end

  test "today shows the plans in effect now, with the corrected price, not the future plan" do
    get valid_time_path
    assert_select "#list-pane", text: /Starter/
    assert_select "#list-pane", text: /\$35/        # Pro, corrected price
    assert_select "#list-pane", text: /Enterprise/, count: 0
  end

  test "a future date reveals the future-effective plan" do
    get valid_time_path(valid: (Date.current + 60).iso8601)
    assert_select "#list-pane", text: /Enterprise/
    assert_select "#list-pane", text: /Starter/
  end

  test "a date before any plan is effective shows nothing" do
    get valid_time_path(valid: (Date.current - 120).iso8601)
    assert_select "#list-pane", text: /No plan is in effect/
  end

  test "reading before the correction shows the earlier price at the same date" do
    before = ValidTimeDemo.before_correction_ms
    assert before, "a correction must exist"
    get valid_time_path(system: before)
    assert_select "#list-pane", text: /\$30/        # Pro, pre-correction price
    assert_select "#list-pane", text: /\$35/, count: 0
  end

  test "an unparseable date falls back to today" do
    get valid_time_path(valid: "not-a-date")
    assert_response :success
    assert_select "#list-pane input[type=date][value=?]", Date.current.iso8601
  end
end
