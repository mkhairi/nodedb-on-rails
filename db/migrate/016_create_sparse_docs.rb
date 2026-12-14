# NodeDB document_strict collection with a SPARSEVECTOR column. Each doc
# stores a weight per vocabulary word, and sparse_score ranks the docs by dot
# product with a query vector.
class CreateSparseDocs < ActiveRecord::Migration[8.0]
  def up
    create_document_strict :sparse_docs do |t|
      t.column :id,    "TEXT PRIMARY KEY"
      t.column :title, :text
      t.column :body,  :text
      t.column :terms, "SPARSEVECTOR"
    end
  end

  def down
    drop_collection :sparse_docs, if_exists: true
  end
end
