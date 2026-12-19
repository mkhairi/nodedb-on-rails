require "test_helper"

class LiveSelectTest < ActiveSupport::TestCase
  include ActionCable::TestHelper

  teardown { LiveSelect.stop }

  test "reads the operation and the id from a change" do
    assert_equal %w[INSERT a1], LiveSelect.parse("INSERT:a1;cursor=v2:g1@0.1.2,g2@0.6.2")
    assert_equal %w[DELETE *], LiveSelect.parse("DELETE:*;cursor=v2:g1@0.1.2")
    assert_equal %w[RESET_REQUIRED lagged:3], LiveSelect.parse("RESET_REQUIRED:lagged:3")
  end

  test "pgwire listens on the app's own port" do
    params = LiveSelect.pg_params({ transport: "pg", host: "h", port: 7432, database: "default" }, {})
    assert_equal [ "h", 7432, "default" ], params.values_at(:host, :port, :dbname)
  end

  test "native listens over pgwire only when NODEDB_PGWIRE_PORT names the port" do
    config = { transport: "native", host: "h", port: 7433, database: "default" }
    assert_nil LiveSelect.pg_params(config, {})
    assert_equal 7432, LiveSelect.pg_params(config, { "NODEDB_PGWIRE_PORT" => "7432" })[:port]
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
    assert_match(/INSERT/, broadcasts("live_articles").last)
  ensure
    article&.destroy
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
