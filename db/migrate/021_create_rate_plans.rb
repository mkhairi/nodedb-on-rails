# Valid-time demo. rate_plans is bitemporal: each row's valid-time period
# (its effective date) is set with the synthetic _ts_valid_from column,
# and reads take AS OF VALID TIME beside AS OF SYSTEM TIME. The rows are
# runtime, demo-managed (effective dates are relative to now), so this
# migration creates only the empty collection.
class CreateRatePlans < ActiveRecord::Migration[8.0]
  def up
    create_collection :rate_plans, engine: :document_strict, bitemporal: true do |t|
      t.column :id,    "TEXT PRIMARY KEY"
      t.column :plan,  :text
      t.column :price, :integer
    end
  end

  def down
    drop_collection :rate_plans, if_exists: true
  end
end
