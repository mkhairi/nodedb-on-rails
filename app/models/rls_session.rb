# A short-lived connection authenticated as a demo user, used to read and
# write rls_notes under the collection's RLS policy. Deliberately not
# ActiveRecord: the policy decides by $auth.username, which is the
# connected user, so the page opens a fresh pgwire connection as that
# user per request, runs its statements, and closes.
#
# The app's own connection is the superuser and bypasses the policy; this
# session is a normal user, so SELECT returns only the user's rows and an
# INSERT claiming another owner is refused by the server.
class RlsSession
  NOTES_SQL = "SELECT id, owner, body, created_at FROM rls_notes".freeze

  def initialize(user)
    @user = user
  end

  # The notes this user sees. The app adds no WHERE clause; the policy
  # filters the rows.
  def notes
    with_conn { |c| c.exec(NOTES_SQL).to_a.sort_by { |r| r["created_at"].to_s } }
  end

  def find_note(id)
    with_conn do |c|
      c.exec_params("#{NOTES_SQL} WHERE id = $1", [ id.to_s ]).to_a.first
    end
  end

  def add_note!(body)
    with_conn do |c|
      c.exec_params(
        "INSERT INTO rls_notes (id, owner, body, created_at) VALUES ($1, $2, $3, $4)",
        [ SecureRandom.uuid, @user.username, body.to_s, Time.current.iso8601 ]
      )
    end
  end

  # Isolation proof: a point read of a row this user does not own returns
  # nothing, because the read policy hides it. Returns the row count the
  # user can see for that id (0 is the proof).
  def foreign_read_count(id)
    with_conn { |c| c.exec_params("SELECT id FROM rls_notes WHERE id = $1", [ id.to_s ]).to_a.size }
  end

  private

  def with_conn
    conn = connect
    yield conn
  ensure
    conn&.close
  end

  def connect
    cfg = ActiveRecord::Base.connection_pool.db_config.configuration_hash
    NodeDB::Connection.connect(
      host:     cfg[:host] || "localhost",
      # The session stays on pgwire, also when the app runs on native.
      port:     cfg[:transport].to_s == "native" ? 6432 : cfg[:port] || 6432,
      dbname:   cfg[:database],
      user:     @user.username,
      password: @user.password
    )
  end
end
