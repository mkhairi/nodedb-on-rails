require "test_helper"

# The demo users and their short-lived, policy-scoped sessions.
class RlsUserTest < ActiveSupport::TestCase
  setup { skip_if_daemon_down! }

  test "ensure_demo! provisions the two users and seeds their rows" do
    RlsUser.ensure_demo!
    assert RlsUser.find_by(id: "rls_alice")
    assert RlsUser.find_by(id: "rls_bob")
    assert RlsNote.exists?(id: "seed-rls_alice-0")
    assert RlsNote.exists?(id: "seed-rls_bob-0")
  end

  test "a session reads only its own rows" do
    RlsUser.ensure_demo!
    # A foreign row must exist for exclusion to mean anything.
    assert RlsNote.exists?(id: "seed-rls_bob-0")
    alice = RlsUser.find_by(id: "rls_alice")
    owners = alice.session.notes.map { |row| row["owner"] }.uniq
    assert_equal [ "rls_alice" ], owners
  end

  test "an insert claiming another owner is refused" do
    RlsUser.ensure_demo!
    alice = RlsUser.find_by(id: "rls_alice")
    id = "forged-#{SecureRandom.hex(3)}"
    assert_raises(PG::InsufficientPrivilege) do
      alice.session.send(:with_conn) do |c|
        c.exec_params(
          "INSERT INTO rls_notes (id, owner, body, created_at) VALUES ($1, $2, $3, $4)",
          [ id, "rls_bob", "forged", Time.current.iso8601 ]
        )
      end
    end
    assert_not RlsNote.exists?(id: id)
  end

  test "ensure_policy! recreates the policy if it was dropped, restoring isolation" do
    RlsUser.ensure_demo!
    conn = ActiveRecord::Base.connection
    conn.execute("DROP RLS POLICY own_rows ON rls_notes")
    alice = RlsUser.find_by(id: "rls_alice")
    # Fail-open now: the foreign row is visible without the policy.
    assert_includes alice.session.notes.map { |row| row["id"] }, "seed-rls_bob-0"
    RlsUser.ensure_demo!
    assert_not_includes alice.session.notes.map { |row| row["id"] }, "seed-rls_bob-0"
  end

  test "a point read of another user's row returns nothing" do
    RlsUser.ensure_demo!
    alice = RlsUser.find_by(id: "rls_alice")
    assert_equal 0, alice.session.foreign_read_count("seed-rls_bob-0")
  end

  test "add_note! writes a row owned by the session user" do
    RlsUser.ensure_demo!
    bob = RlsUser.find_by(id: "rls_bob")
    body = "bob note #{SecureRandom.hex(3)}"
    bob.session.add_note!(body)
    assert RlsNote.where(owner: "rls_bob", body: body).exists?
  end
end
