require "test_helper"

# bin/ci sets NODEDB_REQUIRE_DAEMON, so a daemon that is down fails the run.
# Without it, a single test file still skips on a machine with no daemon.
class DaemonGateTest < ActiveSupport::TestCase
  setup do
    @old = ENV["NODEDB_REQUIRE_DAEMON"]
    define_singleton_method(:nodedb_pgwire_up?) { false }
    define_singleton_method(:nodedb_native_up?) { false }
  end

  teardown { ENV["NODEDB_REQUIRE_DAEMON"] = @old }

  test "a daemon that is down skips the test without the flag" do
    ENV["NODEDB_REQUIRE_DAEMON"] = nil
    assert_raises(Minitest::Skip) { skip_if_daemon_down! }
  end

  test "a daemon that is down fails the test with the flag" do
    ENV["NODEDB_REQUIRE_DAEMON"] = "1"
    error = assert_raises(Minitest::Assertion) { skip_if_daemon_down! }
    assert_not_kind_of Minitest::Skip, error
    assert_match(/unreachable/, error.message)
  end
end
