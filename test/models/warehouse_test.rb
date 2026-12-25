require "test_helper"

# Stored procedures and an ASYNC trigger over the warehouse collections.
# Each test starts from the seeded stock with the routines installed.
class WarehouseTest < ActiveSupport::TestCase
  setup do
    skip_if_daemon_down!
    Warehouse.reset!
  end

  # dev and test share the default database; leave the demo seeded.
  teardown { Warehouse.reset! if native? ? nodedb_native_up? : nodedb_pgwire_up? }

  test "reset seeds the stock and installs the trigger and the procedures" do
    assert_equal Warehouse::SEED, Warehouse.items.to_h { |row| [ row["id"], row["qty"].to_i ] }
    trigger = Warehouse.triggers.find { |row| row["name"] == "stock_audit" }
    assert trigger, "SHOW TRIGGERS has no stock_audit"
    assert_equal "ASYNC", trigger["execution"]
    assert_equal %w[move_stock receive_pallets], Warehouse.procedures.map { |row| row["name"] }.sort
    assert_empty Warehouse.moves
  end

  test "move_stock moves the amount and the trigger audits both rows" do
    assert_nil Warehouse.move!("bolts", "washers", "4")
    assert_equal({ "bolts" => 36, "nuts" => 5, "washers" => 4 }, Warehouse.items.to_h { |row| [ row["id"], row["qty"].to_i ] })
    moves = Warehouse.moves.map { |row| [ row["sku"], row["old_qty"].to_i, row["new_qty"].to_i ] }.sort
    assert_equal [ [ "bolts", 40, 36 ], [ "washers", 0, 4 ] ], moves
  end

  test "move_stock refuses more than the stock and changes nothing" do
    # the server's message, stripped of each transport's prefix
    assert_equal "not enough stock", Warehouse.move!("nuts", "bolts", "6")
    assert_equal Warehouse::SEED, Warehouse.items.to_h { |row| [ row["id"], row["qty"].to_i ] }
    sleep 0.5 # a stray ASYNC row arrives in about 0.1 s
    assert_empty Warehouse.moves
  end

  test "the refusal drops the RAISE wrapper of older and newer servers" do
    [ "bad request: raised exception: not enough stock", "raised exception: not enough stock" ].each do |message|
      assert_equal "not enough stock", Warehouse.send(:server_error, ActiveRecord::StatementInvalid.new(message))
    end
  end

  test "move_stock allows the exact stock, leaving the bin empty" do
    assert_nil Warehouse.move!("nuts", "bolts", "5")
    assert_equal 0, Warehouse.items.find { |row| row["id"] == "nuts" }["qty"].to_i
  end

  test "the wait ends when the audit rows land, inside the query cache" do
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    ActiveRecord::Base.cache { assert_nil Warehouse.move!("bolts", "washers", "4") }
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 1.5
    assert_equal 2, Warehouse.moves.size
  end

  test "receive_pallets loops, and the trigger records one net change per row" do
    assert_nil Warehouse.receive!("nuts", "3", "10")
    assert_equal 35, Warehouse.items.find { |row| row["id"] == "nuts" }["qty"].to_i
    moves = Warehouse.moves.map { |row| [ row["sku"], row["old_qty"].to_i, row["new_qty"].to_i ] }
    assert_equal [ [ "nuts", 5, 35 ] ], moves
  end

  test "bad input is refused before any CALL" do
    assert_match(/two different SKUs/, Warehouse.move!("bolts", "bolts", "1"))
    assert_match(/SKU must be one of/, Warehouse.move!("bolts", "gears", "1"))
    assert_match(/SKU must be one of/, Warehouse.receive!("gears", "1", "1"))
    assert_equal "Amount must be a whole number from 1 to 1000.", Warehouse.move!("bolts", "nuts", "0")
    assert_match(/Amount must be/, Warehouse.move!("bolts", "nuts", "1.5"))
    assert_match(/Amount must be/, Warehouse.move!("bolts", "nuts", "1001"))
    assert_equal "Pallets must be a whole number from 1 to 5.", Warehouse.receive!("nuts", "9", "10")
    assert_match(/Per pallet must be/, Warehouse.receive!("nuts", "1", "1001"))
    assert_equal Warehouse::SEED, Warehouse.items.to_h { |row| [ row["id"], row["qty"].to_i ] }
  end
end
