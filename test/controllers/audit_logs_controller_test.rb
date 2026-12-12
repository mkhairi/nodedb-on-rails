require "test_helper"

# Bitemporal demo collection. Reads and writes are plain ActiveRecord
# on current upstream; time-travel reads via NodeDB::Bitemporal.
class AuditLogsControllerTest < ActionDispatch::IntegrationTest
  setup { skip_if_daemon_down! }

  test "GET /audit_logs renders current entries and version history" do
    get audit_logs_path
    assert_response :success
    assert_match(/BITEMPORAL/, response.body)
    assert_match(/Version history/, response.body)
  end

  test "GET /audit_logs renders the use-case panel" do
    get audit_logs_path
    assert_response :success
    assert_select "#use-case pre code", minimum: 2
    assert_match(/AS OF SYSTEM TIME NULL WHERE id = /, response.body)
    assert_select "#trail"
    assert_select "#as-of"
  end

  test "a corrected entry keeps its trail and the log reads as of each commit" do
    marker = "corr_#{SecureRandom.hex(4)}"
    log = AuditLog.record!(actor: marker, action: "scale", target: "web-02",
                           context: "before #{marker}", recorded_at: Time.current.iso8601)
    log.update!(context: "after #{marker}")

    trail = AuditLog.trail(log.id)
    assert_equal ["before #{marker}", "after #{marker}"], trail.map { |v| v["context"] }
    first_ms, last_ms = trail.map { |v| v["_ts_system"].to_i }
    assert_operator first_ms, :<, last_ms

    context_at = ->(ms) { AuditLog.rows_as_of(ms).find { |row| row["id"] == log.id }&.fetch("context") }
    assert_nil context_at.(first_ms - 1)
    assert_equal "before #{marker}", context_at.(first_ms)
    assert_equal "before #{marker}", context_at.(last_ms - 1)
    assert_equal "after #{marker}",  context_at.(last_ms)

    get audit_logs_path, params: { history: log.id, as_of: first_ms }
    assert_response :success
    assert_select "#trail tbody tr", count: 2
    assert_select "#as-of", text: /before #{marker}/
    assert_select "#as-of", text: /after #{marker}/, count: 0
    assert_includes response.body, CGI.escapeHTML(AuditLog.as_of_sql(first_ms))
  ensure
    # Bitemporal: earlier versions stay in the version history by design.
    AuditLog.where(actor: marker).each(&:destroy)
  end

  test "GET /audit_logs with an unknown history id says so" do
    get audit_logs_path, params: { history: "no-such-entry" }
    assert_response :success
    assert_select "#trail-missing", text: /No entry with the id/
  end

  test "GET /audit_logs ignores a malformed as_of" do
    get audit_logs_path, params: { as_of: "yesterday; DROP" }
    assert_response :success
  end

  test "POST /audit_logs records an entry readable through the model" do
    marker = "test_#{SecureRandom.hex(4)}"
    post audit_logs_path, params: { actor: marker, action_name: "created", target: "/t" }
    assert_redirected_to audit_logs_path

    entries = AuditLog.where(actor: marker).to_a
    assert_equal 1, entries.size
    assert_equal "created", entries.first.action

    versions = AuditLog.versions.select { |v| v["actor"] == marker }
    assert_operator versions.size, :>=, 1
    assert versions.all? { |v| v.key?("_ts_system") }
  ensure
    # Bitemporal: earlier versions stay in the version history by design.
    AuditLog.where(actor: marker).each(&:destroy)
  end
end
