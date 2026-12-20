# A demo user for the row-level-security page. Two are provisioned,
# rls_alice and rls_bob, each a plain user (default tenant) with the
# readwrite role. The shared rls_notes collection carries an RLS policy
# `owner = $auth.username`, so a connection opened as this user reads
# only its own rows (see RlsSession).
#
# This model is the registry row that keeps the generated password, so a
# short-lived session can reconnect across app restarts. Provisioning DDL
# runs over the app's own superuser connection.
class RlsUser < ApplicationRecord
  self.table_name  = "rls_user_registry"
  self.primary_key = "id"

  # label => username. A bare identifier only: the CREATE USER name is
  # unquoted, so the fixed set is also the injection guard.
  DEMO = { "alice" => "rls_alice", "bob" => "rls_bob" }.freeze

  POLICY_SQL = "CREATE RLS POLICY own_rows ON rls_notes " \
               "FOR ALL USING (owner = $auth.username)".freeze

  # Notes the demo seeds per user on first visit, so the two views differ
  # out of the box.
  SEED = {
    "rls_alice" => [ "Alice's private draft", "Only alice reads this" ],
    "rls_bob"   => [ "Bob keeps his own list" ]
  }.freeze

  alias_attribute :username, :id

  def self.demo
    DEMO.values.map { |name| find_by(id: name) }.compact
  end

  # Provision the two demo users, create the policy if it is missing, and
  # seed their notes. Idempotent: safe to run on every request. Returns
  # the demo users.
  def self.ensure_demo!
    ensure_policy!
    users = DEMO.map { |label, name| find_by(id: name) || provision!(label, name) }
    seed_notes!
    users
  end

  # The policy lives in migration 019, but a schema-load path creates the
  # collection without it (the schema dump omits RLS policies). Recreate
  # it here if absent, so no session ever runs against an unguarded
  # collection.
  def self.ensure_policy!
    present = connection.execute("SHOW RLS POLICIES").to_a
      .any? { |row| row["name"] == "own_rows" && row["collection"] == "rls_notes" }
    connection.execute(POLICY_SQL) unless present
  rescue ActiveRecord::StatementInvalid
    # A build without SHOW RLS POLICIES: rely on the migration's policy.
    nil
  end

  # Only ever called when no registry row exists, so a leftover server
  # user from a partial provision is an orphan with a lost password: drop
  # it and recreate with a known password.
  def self.provision!(label, name)
    raise ArgumentError, "unknown demo user #{name}" unless DEMO.value?(name)

    user = new(id: name, label: label, password: SecureRandom.alphanumeric(16),
               created_at: Time.current.iso8601)
    connection.execute("DROP USER IF EXISTS #{user.id}")
    connection.execute("CREATE USER #{user.id} PASSWORD #{connection.quote(user.password)}")
    connection.execute("GRANT readwrite TO #{user.id}")
    user.save!
    user
  end

  # Insert any missing seed notes over the superuser connection.
  def self.seed_notes!
    SEED.each do |owner, bodies|
      bodies.each_with_index do |body, i|
        id = "seed-#{owner}-#{i}"
        next if RlsNote.exists?(id: id)

        RlsNote.create!(id: id, owner: owner, body: body, created_at: Time.current.iso8601)
      end
    end
  end

  private_class_method :provision!, :ensure_policy!, :seed_notes!

  def session
    RlsSession.new(self)
  end
end
