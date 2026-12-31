require "test_helper"

# Bitemporal demo collection. Reads and writes are plain ActiveRecord
# on current upstream; time-travel reads via NodeDB::Bitemporal.
class AuditLogsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @actor = "t_#{SecureRandom.hex(4)}"
    skip_if_daemon_down!
  end

  # Bitemporal: the versions of a deleted entry stay by design.
  teardown { AuditLog.where(actor: @actor).each(&:destroy) unless skipped? }

  def entry(context = "before")
    AuditLog.create!(actor: @actor, action: "scale", target: "web-02", context: context, recorded_at: Time.current.iso8601)
  end

  # An entry with one correction, and the commit times of both versions.
  def corrected_entry
    log = entry
    sleep 0.01
    log.update!(context: "after")
    [ log, *AuditLog.trail(log.id).map { |v| v["_ts_system"].to_i } ]
  end

  test "the use case pane draws every commit of the listed entries" do
    log, first, second = corrected_entry
    get audit_logs_path
    lane = "#timeline svg [data-lane='#{log.id}']"
    assert_select "#timeline svg [data-lane]", AuditLog.count
    assert_select "#{lane} [data-version]", 2
    assert_select "#{lane} [data-correction]", 1
    assert_select "#{lane} [data-version][data-visible]", 1
    assert_select "#{lane} [data-version][data-ts='#{second}'][data-visible]", 1
    # Turbo cannot follow a link inside an SVG, so the links lie over it.
    assert_select "#timeline svg a", 0
    assert_select "#timeline a[href=?][data-turbo-frame=_top][data-lane='#{log.id}']", audit_log_path(log, as_of: first), 1
    [ first, second ].each { |ts| assert_select "#timeline a[href=?][data-turbo-frame=_top]", audit_logs_path(as_of: ts), 1 }
    assert_select "#timeline [data-as-of]", 0
    assert_select "#timeline pre code", text: "SELECT * FROM audit_logs AS OF SYSTEM TIME NULL"
  end

  test "as of a commit, the timeline marks it and the versions visible then" do
    log, first, second = corrected_entry
    lane = "#timeline svg [data-lane='#{log.id}']"
    # Between two commits, the band marks the earlier one.
    get audit_logs_path(as_of: first + 1)
    assert_select "#timeline [data-as-of='#{first}']", 1
    assert_select "#{lane} [data-ts='#{first}'][data-visible]", 1
    assert_select "#{lane} [data-ts='#{second}'][data-visible]", 0
    assert_select "#timeline a[data-lane='#{log.id}'][aria-label$='(listed)']", 1
  end

  test "a deleted entry ends its lane at the delete, and a re-created one has no correction" do
    log, first, = corrected_entry
    log.destroy
    get audit_logs_path(as_of: first)
    assert_select "#timeline svg [data-lane='#{log.id}'] [data-deleted]", 1
    get audit_logs_path
    assert_select "#timeline [data-lane='#{log.id}']", 0

    AuditLog.create!(id: log.id, actor: @actor, action: "scale", target: "web-02", context: "again", recorded_at: Time.current.iso8601)
    get audit_logs_path
    assert_select "#timeline svg [data-lane='#{log.id}'] [data-version]", 3
    assert_select "#timeline svg [data-lane='#{log.id}'] [data-correction]", 1
  end

  test "as of a time before the first commit, the timeline section is absent" do
    get audit_logs_path(as_of: 1)
    assert_select "#timeline", 0
  end

  test "the list is the log now and marks a corrected entry" do
    plain = entry
    log,  = corrected_entry
    get audit_logs_path
    assert_response :success
    assert_split detail: /A deploy trail that keeps its corrections/
    assert_select "#{row(audit_log_path(log))} .ti-history", 1
    assert_select row(audit_log_path(log)), text: /#{@actor} · scale.*web-02.*2 versions/m
    assert_select "#{row(audit_log_path(plain))} .ti-point", 1
    assert_select row(audit_log_path(plain)), text: /version/, count: 0
    assert_select "#list-pane header", text: /\d+ entries, now/
    assert_select "#as-of", 0
    assert_equal AuditLog.count, css_select("#list-pane a[data-turbo-frame=detail]").size
  end

  test "the default pane opens the trail and the commit of a corrected entry" do
    corrected_entry
    get audit_logs_path
    example = css_select("#trail-example a").first["href"]
    id      = example.delete_prefix("#{audit_logs_path}/")
    first   = AuditLog.trail(id).first["_ts_system"]
    assert_select "#trail-example pre", text: AuditLog.history_sql(id)
    assert_select "#as-of-example pre", text: AuditLog.as_of(Integer(first)).to_sql
    assert_select "#as-of-example a[data-turbo-frame=_top][href=?]", audit_logs_path(as_of: first), 1
  end

  test "an entry shows its versions and each one lists the log as of its commit" do
    log, first_ms, last_ms = corrected_entry
    assert_operator first_ms, :<, last_ms

    get audit_log_path(log)
    assert_response :success
    assert_split detail: /#{@actor} · scale/
    assert_select "#{row(audit_log_path(log))}[aria-current=page]", 1
    assert_select "#context pre", text: "after"
    assert_select "#trail tbody tr", 2
    assert_select "#trail tbody tr.bg-muted", text: /after/, count: 1
    assert_select "#detail .query-line code", text: AuditLog.history_sql(log.id)
    assert_equal [ first_ms, last_ms ].map { |ms| audit_log_path(log, as_of: ms) }, css_select("#trail a[data-turbo-frame=_top]").map { |a| a["href"] }
  end

  test "the use case close link takes nothing from the request" do
    get audit_logs_path, params: { pane: "about", host: "evil.example", protocol: "javascript" }
    assert_select "#detail a[aria-label=Close][href=?]", audit_logs_path, 1
  end

  test "an as_of that is not digits lists the log now" do
    get audit_logs_path(as_of: "1 OR 1=1")
    assert_response :success
    assert_select "#list-pane .query-line code", text: AuditLog.order(recorded_at: :desc, id: :asc).limit(50).offset(0).to_sql
  end

  test "as_of shows the list and the entry as they stood at that commit" do
    log, first_ms, last_ms = corrected_entry
    later = entry("later")

    get audit_log_path(log, as_of: last_ms - 1)
    assert_select "#context pre", text: "before"
    assert_select "#trail tbody tr.bg-muted", text: /before/, count: 1
    assert_select "#as-of", text: /As of \d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.#{format("%03d", (last_ms - 1) % 1000)}/
    assert_select "#as-of a[href='#{audit_logs_path}']", text: "Now"
    # A row and the Close button keep the time.
    assert_select "#list-pane a[aria-current=page][href=?]", audit_log_path(log, as_of: last_ms - 1), 1
    assert_select "#detail a[aria-label=Close][href=?]", audit_logs_path(as_of: last_ms - 1), 1
    assert_select row(audit_log_path(later)), 0
    assert_select "#list-pane .query-line code", text: AuditLog.as_of(last_ms - 1).order(recorded_at: :desc, id: :asc).limit(50).offset(0).to_sql

    get audit_log_path(log, as_of: last_ms)
    assert_select "#context pre", text: "after"

    # The list counts the versions of that time.
    assert_select row(audit_log_path(log)), text: /2 versions/
    get audit_logs_path(as_of: last_ms - 1)
    assert_select "#{row(audit_log_path(log))} .ti-point", 1
    # The form keeps the list, and so does its Cancel.
    get new_audit_log_path(as_of: last_ms - 1)
    assert_select "#detail a[href=?]", audit_logs_path(as_of: last_ms - 1)

    get audit_log_path(log, as_of: first_ms - 1)
    assert_response :success
    assert_select row(audit_log_path(log)), 0
    assert_select "#deleted", 0
    assert_select "#context h3", text: /of the first version, which is newer than/
    assert_select "#trail tbody tr.bg-muted", 0
  end

  test "a deleted entry leaves the list and keeps its versions" do
    log, first_ms, = corrected_entry
    log.destroy
    get audit_log_path(log)
    assert_response :success
    assert_select "#deleted", text: /is deleted/
    assert_select "#trail tbody tr", 2
    # Two versions and the delete.
    assert_select "#detail .query-line", text: /3 rows/
    assert_select row(audit_log_path(log)), 0

    # The entry was live at its first commit, and gone at the delete.
    get audit_log_path(log, as_of: first_ms)
    assert_select "#{row(audit_log_path(log))}[aria-current=page]", 1
    assert_select "#deleted", 0
    deleted_ms = AuditLog.history(log.id, include_tombstones: true).last["_ts_system"]
    get audit_log_path(log, as_of: deleted_ms)
    assert_select "#deleted", text: /was deleted at that time/
    assert_select "#context h3", text: /of the last version before/
  end

  test "an unknown id answers 404 beside the list" do
    get audit_log_path("no-such-entry")
    assert_response :not_found
    assert_split detail: /No entry has this id/
    assert_select "#detail .query-line code", text: AuditLog.history_sql("no-such-entry")
    get "/audit_logs/nope.json"
    assert_response :not_found
  end

  test "a malformed as_of shows the log now and an old one shows an empty log" do
    [ "yesterday; DROP", "9" * 40, [ "1" ], "-5" ].each do |value|
      get audit_logs_path, params: { as_of: value }
      assert_response :success
      assert_select "#as-of", 0
    end
    get audit_logs_path, params: { as_of: "0" }
    assert_select "#as-of", text: /1970-01-01 00:00:00\.000, 0 entries/
    assert_select "#list-pane", text: /The log was empty at that time/
  end

  test "a new entry opens, and an empty context becomes an object" do
    get new_audit_log_path
    assert_split detail: /Record an entry/
    post audit_logs_path, params: { audit_log: { actor: @actor, action: "created", target: "/t", context: "" } }
    log = AuditLog.find_by(actor: @actor)
    assert_redirected_to audit_log_path(log)
    assert_equal [ "created", "/t", "{}" ], [ log.action, log.target, log.context ]
    follow_redirect!
    assert_split detail: /Entry recorded/
    assert_select "#trail h3", text: /never corrected/
  end

  test "an invalid entry keeps the typed text" do
    post audit_logs_path, params: { audit_log: { actor: @actor, action: "", target: "", context: '{"a":1}' } }
    assert_response :unprocessable_entity
    assert_split detail: /2 errors/
    assert_select "#audit-form input[name='audit_log[actor]'][value=?]", @actor
    assert_select "#audit-form input[aria-invalid=true]", 2
    assert_nil AuditLog.find_by(actor: @actor)
  end
end
