# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 25) do
  create_document_strict "articles" do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :title, "text"
    t.column :body, "text"
    t.column :status, "TEXT DEFAULT 'draft'"
    t.column :section, "text"
  end

  create_document_strict "audit_logs", bitemporal: true do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :actor, "text"
    t.column :action, "text"
    t.column :target, "text"
    t.column :context, "text"
    t.column :recorded_at, "text"
  end

  create_collection "crdt_notes", engine_options: {crdt: true} do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :title, "text"
    t.column :body, "text"
  end

  # Cell order, tile order, GEOREF and WITH options are not in DESCRIBE: the server defaults apply.
  create_array "elevation",
    dims: {lon: "INT64 [0..29]", lat: "INT64 [0..29]"},
    attrs: {height: "FLOAT64", label: "STRING"},
    tile_extents: [10, 10]

  create_collection "embeddings"
  create_fulltext_index "embeddings_title_ft", on: "embeddings", column: "title"
  # vector index "idx_embeddings_emb" on "embeddings" ("embedding") is not dumped: NodeDB reports its metric only when it holds a vector. After a schema load, run:
  #   create_vector_index "idx_embeddings_emb", on: "embeddings", column: "embedding", dim: ..., metric: ...

  create_document_strict "feed_orders" do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :customer, "text"
    t.column :total, "decimal"
    t.column :status, "text"
    t.column :placed_at, "timestamp"
  end

  create_document_strict "feed_receipts" do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :station, "text"
    t.column :order_id, "text"
    t.column :event_type, "text"
    t.column :deliveries, "integer"
    t.column :handled_at, "timestamp"
  end

  create_kv "file_blobs" do |t|
    t.column :key, "TEXT PRIMARY KEY"
    t.column :value, "text"
  end

  create_collection "heartbeats"

  create_kv "kv_sessions" do |t|
    t.column :key, "TEXT PRIMARY KEY"
    t.column :value, "text"
  end

  create_document_strict "locations" do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :name, "text"
    t.column :lat, "float"
    t.column :lon, "float"
  end

  create_timeseries "metrics" do |t|
    t.column :timestamp, "TIMESTAMP TIME_KEY"
    t.column :host, "text"
    t.column :value, "float"
  end

  create_columnar "page_views" do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :path, "text"
    t.column :country, "text"
    t.column :device, "text"
    t.column :latency_ms, "float"
    t.column :bytes, "integer"
  end

  create_spatial "pickups" do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :geom, "GEOMETRY SPATIAL_INDEX"
    t.column :zone, "text"
    t.column :fare, "float"
  end

  create_document_strict "posts" do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :title, "text"
    t.column :body, "text"
    t.column :topic, "text"
  end
  create_fulltext_index "posts_body_ft", on: "posts", column: "body"

  create_collection "profiles"

  create_document_strict "rate_plans", bitemporal: true do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :plan, "text"
    t.column :price, "integer"
  end

  create_document_strict "rls_notes" do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :owner, "text"
    t.column :body, "text"
    t.column :created_at, "text"
  end

  create_document_strict "rls_user_registry" do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :label, "text"
    t.column :password, "text"
    t.column :created_at, "text"
  end

  create_collection "social_nodes"

  create_document_strict "sparse_docs" do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :title, "text"
    t.column :body, "text"
    t.column :terms, "SPARSEVECTOR"
  end

  create_document_strict "stock_items" do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :name, "text"
    t.column :qty, "integer"
  end

  create_document_strict "stock_moves" do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :sku, "text"
    t.column :old_qty, "integer"
    t.column :new_qty, "integer"
    t.column :moved_at, "timestamp"
  end

  create_document_strict "stored_files" do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :filename, "text"
    t.column :content_type, "text"
    t.column :byte_size, "integer"
    t.column :uploaded_at, "text"
  end

  create_document_strict "tenant_registry" do |t|
    t.column :id, "TEXT PRIMARY KEY"
    t.column :username, "text"
    t.column :password, "text"
    t.column :created_at, "text"
  end

  # row policy "own_rows" on "rls_notes" is not dumped: NodeDB does not report its predicate.
  # A schema load leaves the rows of "rls_notes" open until the app creates the policy again.
end
