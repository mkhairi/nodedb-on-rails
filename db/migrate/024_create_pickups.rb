# NodeDB spatial collection: one row per taxi pickup. SPATIAL_INDEX puts
# an R*-tree on geom, and ST_Within reads through it. db/seeds.rb fills
# the rows (Pickup.seed!).
class CreatePickups < ActiveRecord::Migration[8.0]
  def up
    create_spatial :pickups do |t|
      t.column :id,   "TEXT PRIMARY KEY"
      t.column :geom, "GEOMETRY SPATIAL_INDEX"
      t.column :zone, :text
      t.column :fare, :float
    end
  end

  def down
    drop_collection :pickups, if_exists: true
  end
end
