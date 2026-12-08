class AddTopicToPosts < ActiveRecord::Migration[8.0]
  # Forum topic, used for facet counts and as a filter next to
  # text_match(). Guarded because bin/setup re-runs every migration.
  def up
    return if columns(:posts).any? { |c| c.name == "topic" }

    execute "ALTER COLLECTION posts ADD COLUMN topic TEXT"
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
