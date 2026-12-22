require "test_helper"

class LiveSelectTest < ActiveSupport::TestCase
  include ActionCable::TestHelper

  teardown { LiveSelect.stop }

  test "reads the operation and the id from a change" do
    assert_equal %w[INSERT a1], LiveSelect.parse("INSERT:a1;cursor=v2:g1@0.1.2,g2@0.6.2")
    assert_equal %w[DELETE *], LiveSelect.parse("DELETE:*;cursor=v2:g1@0.1.2")
    assert_equal %w[RESET_REQUIRED lagged:3], LiveSelect.parse("RESET_REQUIRED:lagged:3")
    assert_equal [], LiveSelect.parse("")
    assert_equal %w[FOO], LiveSelect.parse("FOO")
  end

  test "the listener survives an error that is not a PG::Error" do
    LiveSelect.retry_after = 0.01
    calls = 0
    listener = LiveSelect.new("t", {})
    listener.define_singleton_method(:listen) do
      calls += 1
      raise ArgumentError, "odd payload" if calls == 1
      sleep
    end
    listener.run
    wait_until { calls >= 2 }
    assert listener.alive?
  ensure
    listener&.stop
    LiveSelect.retry_after = 5
  end

  test "pgwire listens on the app's own port" do
    params = LiveSelect.pg_params({ transport: "pg", host: "h", port: 7432, database: "default" }, {})
    assert_equal [ "h", 7432, "default" ], params.values_at(:host, :port, :dbname)
  end

  test "native listens over pgwire only when NODEDB_PGWIRE_PORT names the port" do
    config = { transport: "native", host: "h", port: 7433, database: "default" }
    assert_nil LiveSelect.pg_params(config, {})
    assert_equal 7432, LiveSelect.pg_params(config, { "NODEDB_PGWIRE_PORT" => "7432" })[:port]
    assert_nil LiveSelect.pg_params(config, { "NODEDB_PGWIRE_PORT" => "" })
  end

  test "a write from another connection reaches the stream" do
    skip_if_daemon_down!
    unless LiveSelect.pg_params
      return assert_equal :needs_pgwire, LiveSelect.start(Article.table_name, enabled: true)
    end

    assert_equal :on, LiveSelect.start(Article.table_name, enabled: true)
    wait_until { LiveSelect.subscribed?(Article.table_name) }
    article = Article.create!(title: "live #{SecureRandom.hex(4)}", body: "b", section: "live-test")
    wait_until { broadcasts("live_articles").any? { |message| message.include?(article.id.to_s) } }
    assert_match(/INSERT/, broadcasts("live_articles").find { |message| message.include?(article.id.to_s) })
  ensure
    article&.destroy
  end

  test "a reconnect tells open lists to re-read" do
    skip_if_daemon_down!
    unless LiveSelect.pg_params
      return assert_equal :needs_pgwire, LiveSelect.start(Article.table_name, enabled: true)
    end

    LiveSelect.retry_after = 0.01
    LiveSelect.start(Article.table_name, enabled: true)
    wait_until { LiveSelect.subscribed?(Article.table_name) }
    LiveSelect.instance_variable_get(:@listeners)[Article.table_name].instance_variable_get(:@conn).finish
    wait_until { broadcasts("live_articles").any? { |message| message.include?("RESUBSCRIBED") } }
    assert broadcasts("live_articles").any? { |message| message.include?("RESUBSCRIBED") }
  ensure
    LiveSelect.retry_after = 5
  end

  private

  def wait_until(seconds = 5)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
    until yield
      flunk "timed out after #{seconds} s" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.1
    end
  end
end
