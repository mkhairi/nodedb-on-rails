# NodeDB CRDT collection: WITH (crdt='true') makes the server keep the
# collection as a Loro CRDT document and record each write as an operation.
# DESCRIBE shows no crdt flag, so the schema dumper writes create_collection
# without the crdt option and a schema load recreates a plain collection. bin/setup
# runs the migrations, so this migration is the source of truth.
class CreateCrdtNotes < ActiveRecord::Migration[8.0]
  def up
    create_collection :crdt_notes, engine_options: { crdt: "true" } do |t|
      t.column :id,    "TEXT PRIMARY KEY"
      t.column :title, :text
      t.column :body,  :text
    end
  end

  def down
    drop_collection :crdt_notes, if_exists: true
  end
end
