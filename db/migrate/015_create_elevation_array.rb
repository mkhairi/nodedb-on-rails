# NodeDB array: a grid of cells addressed by lon and lat. A second CREATE
# raises an error that contains "already exists", and bin/setup skips it.
# NodeDB rejects CREATE ARRAY and DROP ARRAY inside a transaction block, and
# db:migrate wraps each migration in one. This migration turns that off.
class CreateElevationArray < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  def up
    create_array :elevation,
      dims: { lon: 0..29, lat: 0..29 },
      attrs: { height: :float64, label: :string },
      tile_extents: [ 10, 10 ],
      cell_order: :hilbert
  end

  # DROP COLLECTION does not remove an array. DROP ARRAY does.
  def down
    drop_array :elevation, if_exists: true
  end
end
