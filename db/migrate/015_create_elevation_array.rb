# NodeDB array: a grid of cells addressed by lon and lat. The adapter has no
# array helper, so the DDL is raw SQL from ElevationGrid. A second CREATE
# raises an error that contains "already exists", and bin/setup skips it.
# The schema dumper writes only a comment line for an array, so a schema load
# does not recreate it. This migration does.
class CreateElevationArray < ActiveRecord::Migration[8.0]
  def up
    execute ElevationGrid.create_sql
  end

  def down
    execute "DROP ARRAY IF EXISTS elevation"
  end
end
