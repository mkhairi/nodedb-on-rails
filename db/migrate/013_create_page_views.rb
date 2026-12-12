# NodeDB columnar collection: one row per page view, read with
# aggregates. Every INSERT must carry `id`.
class CreatePageViews < ActiveRecord::Migration[8.0]
  def up
    create_columnar :page_views do |t|
      t.column :id,         "TEXT PRIMARY KEY"
      t.column :path,       :text
      t.column :country,    :text
      t.column :device,     :text
      t.column :latency_ms, :float
      t.column :bytes,      :integer
    end
  end

  def down
    drop_collection :page_views, if_exists: true
  end
end
