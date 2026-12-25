class CreateArticles < ActiveRecord::Migration[8.0]
  def up
    create_document_strict :articles do |t|
      t.column :id,    "TEXT PRIMARY KEY"
      t.column :title, :text
      t.column :body,  :text
      # Editorial workflow: an article starts as a draft.
      t.column :status,  "TEXT DEFAULT 'draft'"
      t.column :section, :text
    end
  end

  def down
    drop_collection :articles, if_exists: true
  end
end
