require "test_helper"

# The valid-time service: effective-dated reads over a bitemporal
# collection, with a backdated price correction on one plan.
class ValidTimeDemoTest < ActiveSupport::TestCase
  setup do
    skip_if_daemon_down!
    ValidTimeDemo.reset!
  end

  teardown { ValidTimeDemo.reset! if native? ? nodedb_native_up? : nodedb_pgwire_up? }

  def ms(offset) = (Time.current + offset).to_i * 1000

  test "reset! seeds three plans" do
    assert_equal 3, ValidTimeDemo.count
  end

  test "as of now shows the past-effective plans with the corrected price" do
    rows = ValidTimeDemo.plans_as_of(ms(0))
    assert_equal %w[starter pro], rows.map { |r| r["id"] }
    assert_equal 35, rows.find { |r| r["id"] == "pro" }["price"].to_i
  end

  test "a future valid time reveals the future-effective plan" do
    ids = ValidTimeDemo.plans_as_of(ms(60.days)).map { |r| r["id"] }
    assert_includes ids, "ent"
  end

  test "a valid time before any effective date is empty" do
    assert_empty ValidTimeDemo.plans_as_of(ms(-120.days))
  end

  test "versions carries every system-time version, both axes" do
    versions = ValidTimeDemo.versions
    assert_equal 4, versions.size # pro has two
    # Pro's two versions share one effective date and differ in system time.
    pro = versions.select { |v| v["id"] == "pro" }
    assert_equal 2, pro.size
    assert_equal 1, pro.map { |v| v["_ts_valid_from"] }.uniq.size
    assert_equal 2, pro.map { |v| v["_ts_system"] }.uniq.size
  end

  test "reading before the correction shows the earlier price" do
    before = ValidTimeDemo.before_correction_ms
    assert before
    pro = ValidTimeDemo.plans_as_of(ms(0), before).find { |r| r["id"] == "pro" }
    assert_equal 30, pro["price"].to_i
  end
end
