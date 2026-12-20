require "test_helper"

# The procedures page: stock in the list, the move and receive forms, the
# audit rows the trigger writes, and the routine DDL in the use case.
class ProceduresControllerTest < ActionDispatch::IntegrationTest
  setup do
    skip_if_daemon_down!
    Warehouse.reset!
  end

  teardown { Warehouse.reset! if native? ? nodedb_native_up? : nodedb_pgwire_up? }

  test "GET /procedures renders the stock, the forms and the routine DDL" do
    get procedures_path
    assert_response :success
    assert_split detail: /Use case/
    Warehouse::SEED.each_key { |sku| assert_select "#list-pane", text: /#{Warehouse::SKUS.fetch(sku)}/ }
    assert_select "#list-pane .query-line code", text: /FROM stock_items/
    assert_select "#detail form[action='#{move_procedures_path}'] select[name=from] option", Warehouse::SKUS.size
    assert_select "#detail form[action='#{receive_procedures_path}'] input[name=pallets]"
    assert_select "#use-case pre code", text: /CREATE OR REPLACE TRIGGER stock_audit AFTER UPDATE ON stock_items/
    assert_select "#use-case pre code", text: /CREATE OR REPLACE PROCEDURE move_stock/
    assert_select "#use-case pre code", text: /FOR i IN 1\.\.pallets LOOP/
  end

  test "a move redirects with a notice and the audit rows show" do
    post move_procedures_path, params: { from: "bolts", to: "washers", amount: "4" }
    assert_redirected_to procedures_path
    assert_match(/Moved 4/, flash[:notice])
    follow_redirect!
    assert_select "#moves tbody tr", 2
    assert_select "#moves", text: /40\s*→\s*36/
  end

  test "a move larger than the stock shows the procedure's exception" do
    post move_procedures_path, params: { from: "nuts", to: "bolts", amount: "50" }
    assert_redirected_to procedures_path
    assert_equal "Refused: not enough stock", flash[:alert]
  end

  test "receiving pallets redirects with a notice" do
    post receive_procedures_path, params: { sku: "nuts", pallets: "3", per_pallet: "10" }
    assert_redirected_to procedures_path
    assert_equal "Received 3 pallets of 10 nuts.", flash[:notice]
    follow_redirect!
    assert_select "#list-pane", text: /35/
    assert_select "#moves", text: /5\s*→\s*35/
  end

  test "reset restores the seeded stock" do
    Warehouse.move!("bolts", "washers", "4")
    post reset_procedures_path
    assert_redirected_to procedures_path
    assert_equal Warehouse::SEED, Warehouse.items.to_h { |row| [ row["id"], row["qty"].to_i ] }
    assert_empty Warehouse.moves
  end
end
