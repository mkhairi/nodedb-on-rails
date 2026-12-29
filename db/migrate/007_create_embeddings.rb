class CreateEmbeddings < ActiveRecord::Migration[8.0]
  # Vector engine demo. A schemaless document collection + a vector index
  # on `embedding` (dim 3, hand-typeable) declared METRIC cosine. The
  # search ranks and reports by cosine distance. This mirrors the
  # feature_smoke recipe:
  # `SEARCH … USING VECTOR()` returns id, surrogate, distance and the
  # document fields. The UI lists a fixed seed catalog next to the search.
  # bin/setup skips a migration at its first "already exists" error. The checks
  # keep one existing object from leaving the rest out.
  def up
    create_collection :embeddings, if_not_exists: true
    unless connection.index_name_exists?(:embeddings, "idx_embeddings_emb")
      create_vector_index "idx_embeddings_emb",
                          on: :embeddings, column: :embedding,
                          metric: :cosine, dim: 3
    end
    # Hybrid search needs a BM25 index on the title. CREATE FULLTEXT INDEX
    # does not index rows that exist already, so it comes before the seeds.
    unless connection.index_name_exists?(:embeddings, "embeddings_title_ft")
      create_fulltext_index "embeddings_title_ft", on: :embeddings, column: :title
    end
  end

  def down
    drop_fulltext_index "embeddings_title_ft" rescue nil
    drop_vector_index "idx_embeddings_emb" rescue nil
    drop_collection :embeddings, if_exists: true
  end
end
