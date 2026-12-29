# Procedures-and-triggers demo. stock_items holds the stock, and
# stock_moves takes the audit row an ASYNC trigger writes on each stock
# change. The rows, the trigger and the procedures are demo-managed
# (Warehouse.ensure! and reset!), so this migration creates only the empty
# collections. db/schema.rb does not dump triggers or procedures.
class CreateWarehouse < ActiveRecord::Migration[8.0]
  # bin/setup skips a migration at its first "already exists" error. The checks
  # keep one existing object from leaving the rest out.
  def up
    create_collection :stock_items, engine: :document_strict, if_not_exists: true do |t|
      t.column :id,   "TEXT PRIMARY KEY"
      t.column :name, :text
      t.column :qty,  :integer
    end
    create_collection :stock_moves, engine: :document_strict, if_not_exists: true do |t|
      t.column :id,       "TEXT PRIMARY KEY"
      t.column :sku,      :text
      t.column :old_qty,  :integer
      t.column :new_qty,  :integer
      t.column :moved_at, :timestamp
    end
  end

  def down
    execute "DROP TRIGGER IF EXISTS stock_audit ON stock_items"
    execute "DROP PROCEDURE IF EXISTS move_stock"
    execute "DROP PROCEDURE IF EXISTS receive_pallets"
    drop_collection :stock_moves, if_exists: true
    drop_collection :stock_items, if_exists: true
  end
end
