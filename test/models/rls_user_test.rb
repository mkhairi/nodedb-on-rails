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
    alice = RlsUser.find_by(id: "rls_alice")
    owners = alice.session.notes.map { |row| row["owner"] }.uniq
    assert_equal [ "rls_alice" ], owners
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
