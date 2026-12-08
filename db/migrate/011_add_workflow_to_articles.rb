class AddWorkflowToArticles < ActiveRecord::Migration[8.0]
  # Editorial workflow columns. Raw NodeDB DDL: existing rows read the
  # DEFAULT, so the knowledge base starts out as drafts. Guarded per
  # column because bin/setup re-runs every migration.
  def up
    names = columns(:articles).map(&:name)
    execute "ALTER COLLECTION articles ADD COLUMN status TEXT DEFAULT 'draft'" unless names.include?("status")
    execute "ALTER COLLECTION articles ADD COLUMN section TEXT" unless names.include?("section")
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
