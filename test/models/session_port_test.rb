require "test_helper"

# The row-level-security and tenant sessions always speak pgwire. These tests
# read the port each one asks for. They open no connection.
class SessionPortTest < ActiveSupport::TestCase
  User = Struct.new(:username, :password)

  test "over native both sessions use NODEDB_PGWIRE_PORT" do
    assert_equal [ 7432, 7432 ], ports({ transport: "native", port: 7433 }, "7432")
  end

  test "over native on the default port both sessions default to 6432" do
    assert_equal [ 6432, 6432 ], ports({ transport: "native", port: 6433 }, nil)
    assert_equal [ 6432, 6432 ], ports({ transport: "native", port: 6433 }, "")
  end

  test "over native off the default ports, a missing or bad variable raises and opens no connection" do
    { nil => /Set NODEDB_PGWIRE_PORT/, "" => /Set NODEDB_PGWIRE_PORT/, "abc" => /not a number.*"abc"/ }.each do |value, message|
      [ [ RlsSession, :connect ], [ TenantSession, :connect_with_retry ] ].each do |session, connect|
        calls = with_config({ transport: "native", port: 7433 }) do
          with_pgwire_port(value) do
            capture_connects do
              error = assert_raises(PG::ConnectionBad) { session.new(User.new("u", "p")).send(connect) }
              assert_match message, error.message
            end
          end
        end
        assert_empty calls
      end
    end
  end

  test "over pgwire both sessions use the app's own port" do
    assert_equal [ 7440, 7440 ], ports({ transport: "pg", port: 7440 }, "7432")
  end

  private

  # The port of RlsSession, then of TenantSession.
  def ports(config, pgwire_port)
    user = User.new("u", "p")
    with_config(config) do
      with_pgwire_port(pgwire_port) do
        capture_connects do
          RlsSession.new(user).send(:connect)
          TenantSession.new(user).send(:connect_with_retry)
        end
      end
    end.pluck(:port)
  end

  # Minitest 6 ships no stub: swap the methods, then restore them.
  def capture_connects
    calls = []
    original = NodeDB::Connection.method(:connect)
    NodeDB::Connection.define_singleton_method(:connect) { |**params| calls << params }
    yield
    calls
  ensure
    NodeDB::Connection.define_singleton_method(:connect, original)
  end

  def with_config(hash)
    db_config = ActiveRecord::Base.connection_pool.db_config
    db_config.define_singleton_method(:configuration_hash) { hash }
    yield
  ensure
    db_config.singleton_class.remove_method(:configuration_hash)
  end

  def with_pgwire_port(value)
    old = ENV["NODEDB_PGWIRE_PORT"]
    ENV["NODEDB_PGWIRE_PORT"] = value
    yield
  ensure
    ENV["NODEDB_PGWIRE_PORT"] = old
  end
end
