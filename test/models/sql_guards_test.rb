require "test_helper"

# Request values reach raw SQL text in a few models. Each guard below raises
# before the statement runs. config/brakeman.ignore relies on them.
class SqlGuardsTest < ActiveSupport::TestCase
  setup { skip_if_daemon_down! }

  # An array that does not exist: a missing guard ends in a server error, not a write.
  MISSING = "sql_guard_missing"

  test "ElevationGrid refuses a bad name, coordinate, height or label" do
    [
      [ /invalid array name/,        -> { ElevationGrid.count_sql("Bad-Name") } ],
      [ /invalid value for Integer/, -> { ElevationGrid.delete_cell("29) OR (1", 3, name: MISSING) } ],
      [ /invalid value for Integer/, -> { ElevationGrid.upsert_cells([ [ "29) VALUES (1", 3, 1.0, "ridge" ] ], name: MISSING) } ],
      [ /invalid value for Float/,   -> { ElevationGrid.upsert_cells([ [ 29, 3, "1), (2", "ridge" ] ], name: MISSING) } ],
      [ /height out of range/,       -> { ElevationGrid.upsert_cells([ [ 29, 3, 1e9, "ridge" ] ], name: MISSING) } ],
      [ /unknown label/,             -> { ElevationGrid.upsert_cells([ [ 29, 3, 1.0, "x')" ] ], name: MISSING) } ]
    ].each do |message, call|
      assert_match message, assert_raises(ArgumentError, &call).message
    end
  end

  test "Tenant.provision! refuses a name outside NAME_RE before any DDL" do
    # The adapter refuses this name too, so a missing NAME_RE raises there, before any DDL.
    error = assert_raises(ActiveRecord::RecordInvalid) { Tenant.provision!("bad name") }
    assert_match(/must be 3-30 chars/, error.message)
  end

  test "AuditLog.as_of_sql takes an integer only" do
    assert_raises(ArgumentError) { AuditLog.as_of_sql("1 OR 1=1") }
  end
end
