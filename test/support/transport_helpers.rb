require "socket"

# Shared helpers for tests that need to (a) detect the active NodeDB
# transport, (b) skip themselves when a known upstream bug rules out a
# specific transport, or (c) reach the SHOW-command surface without
# raising on a stricter NodeDB build.
module TransportHelpers
  NATIVE = "native".freeze
  PGWIRE = "pg".freeze

  def transport
    ENV.fetch("NODEDB_TRANSPORT", PGWIRE)
  end

  def native?
    transport == NATIVE
  end

  def pgwire?
    !native?
  end

  # Mark a test as known-broken on the native transport. The skip
  # message includes the linked upstream bug so future retests are
  # easy to track down.
  def skip_native(reason)
    skip("native transport: #{reason}") if native?
  end

  # Mark a test as known-broken on pgwire. Mirror of skip_native.
  def skip_pgwire(reason)
    skip("pgwire transport: #{reason}") if pgwire?
  end

  def app_port = ActiveRecord::Base.connection_db_config.configuration_hash[:port]
  def pgwire_port = ((pgwire? && app_port) || ENV["NODEDB_PGWIRE_PORT"].presence || 6432).to_i
  def native_port = ((native? && app_port) || ENV["NODEDB_NATIVE_PORT"].presence || 6433).to_i

  # Runs the block as if the app ran native on a port that is not a NodeDB
  # default, with pgwire_port in NODEDB_PGWIRE_PORT. The app's own connection
  # stays as it is. Minitest 6 ships no stub: swap the config, then restore it.
  def with_native_off_default_ports(pgwire_port: nil)
    old = ENV["NODEDB_PGWIRE_PORT"]
    ENV["NODEDB_PGWIRE_PORT"] = pgwire_port
    WireRead.singleton_class.class_eval do
      alias_method :app_config, :config
      define_method(:config) { { transport: "native", host: "127.0.0.1", port: 7433 } }
    end
    yield
  ensure
    ENV["NODEDB_PGWIRE_PORT"] = old
    WireRead.singleton_class.class_eval do
      alias_method :config, :app_config
      remove_method :app_config
      private :config
    end
  end

  # True only when the NodeDB pgwire port (default 6432) is reachable. Used
  # to skip the entire suite cleanly when the daemon isn't running.
  def nodedb_pgwire_up?
    Socket.tcp("localhost", pgwire_port, connect_timeout: 1) { true }
  rescue StandardError
    false
  end

  def nodedb_native_up?
    Socket.tcp("localhost", native_port, connect_timeout: 1) { true }
  rescue StandardError
    false
  end

  # bin/ci sets NODEDB_REQUIRE_DAEMON: there a daemon that is down is an
  # error. Without it the test skips.
  def skip_if_daemon_down!
    down = if pgwire? && !nodedb_pgwire_up? then "NodeDB pgwire :#{pgwire_port} unreachable"
    elsif native? && !nodedb_native_up? then "NodeDB native :#{native_port} unreachable"
    end
    return unless down

    ENV["NODEDB_REQUIRE_DAEMON"].present? ? flunk(down) : skip(down)
  end
end
