# Hybrid search needs a BM25 index on the title of the schemaless
# `embeddings` collection. CREATE FULLTEXT INDEX does not index rows that
# exist already. Rows inserted before this index are not text-searchable
# until they are re-inserted, and db/seeds.rb re-inserts the samples.
class AddFulltextIndexToEmbeddings < ActiveRecord::Migration[8.0]
  def up
    create_fulltext_index "embeddings_title_ft", on: :embeddings, column: :title
  end

  def down
    drop_fulltext_index "embeddings_title_ft"
  end
end
