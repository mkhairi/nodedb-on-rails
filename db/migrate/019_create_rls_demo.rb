# Row-level security demo. One shared collection, rls_notes, holds every
# demo user's notes; an RLS policy scopes each connection to its own rows
# by matching owner against $auth.username. The app's own (superuser)
# connection bypasses the policy, so AR reads here see every row.
#
# rls_user_registry keeps the demo users' generated passwords in
# plaintext so the per-request RlsSession can reconnect across restarts
# (demo-only convenience; this app is disposable-data alpha by policy).
class CreateRlsDemo < ActiveRecord::Migration[8.0]
  def up
    create_document_strict :rls_notes do |t|
      t.column :id,         "TEXT PRIMARY KEY"
      t.text   :owner # the NodeDB username that owns the row
      t.text   :body
      t.text   :created_at
    end

    create_collection :rls_user_registry, engine: :document_strict, id: false do |t|
      t.column :id, "TEXT PRIMARY KEY" # the NodeDB username
      t.text :label
      t.text :password
      t.text :created_at
    end

    execute "CREATE RLS POLICY own_rows ON rls_notes FOR ALL USING (owner = $auth.username)"
  end

  def down
    execute "DROP RLS POLICY own_rows ON rls_notes"
    drop_collection :rls_user_registry, if_exists: true
    drop_collection :rls_notes, if_exists: true
  end
end
