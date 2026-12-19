require "application_system_test_case"

class AuditLogTest < ApplicationSystemTestCase
  setup { @actor = "t_#{SecureRandom.hex(4)}" }
  teardown { AuditLog.where(actor: @actor).each(&:destroy) }

  # Turbo reads link.href as a string. An SVG link's href is an object, so a
  # click on one throws and the browser loads the page in full.
  test "a timeline column and bar open as Turbo visits" do
    log = AuditLog.create!(actor: @actor, action: "scale", target: "web-02", context: "before", recorded_at: Time.current.iso8601)
    sleep 0.01
    log.update!(context: "after")
    first = AuditLog.trail(log.id).first["_ts_system"].to_i

    visit "/audit_logs"
    execute_script("window.sameDocument = true")
    # Bars lie over the columns, so a real click at a column's centre can hit
    # a bar. The click still goes through Turbo's handler.
    execute_script("arguments[0].click()", find("#timeline a[href='/audit_logs?as_of=#{first}']"))
    assert_selector "#as-of"
    assert_current_path "/audit_logs?as_of=#{first}"
    find("#timeline a[data-lane='#{log.id}'][href='/audit_logs/#{log.id}?as_of=#{first}']").click
    assert_selector "#detail h2", text: "#{@actor} · scale"
    assert evaluate_script("window.sameDocument"), "the clicks loaded a new document"
    assert_no_browser_errors
  end
end
