class CreateEmbeddings < ActiveRecord::Migration[8.0]
  # Vector engine demo. A schemaless document collection + a vector index
  # on `embedding` (dim 3, hand-typeable) declared METRIC cosine. Upstream
  # 05905cb68 and later rank and report by cosine distance. Older builds
  # used squared L2. This mirrors the feature_smoke recipe:
  # `SEARCH … USING VECTOR()` returns id, surrogate, distance and the
  # document fields. The UI lists a fixed seed catalog next to the search.
  def up
    create_collection :embeddings
    create_vector_index "idx_embeddings_emb",
                        on: :embeddings, column: :embedding,
                        metric: :cosine, dim: 3
  end

  def down
    drop_vector_index "idx_embeddings_emb" rescue nil
    drop_collection :embeddings, if_exists: true
  end
end
