require "test_helper"

class KvSessionsControllerTest < ActionDispatch::IntegrationTest
  setup { skip_if_daemon_down! }

  test "GET /kv_sessions returns 200" do
    get kv_sessions_path
    assert_response :success
  end

  test "GET /kv_sessions renders the use-case panel, counter and budget" do
    get kv_sessions_path
    assert_response :success
    assert_select "#use-case pre code", minimum: 4
    assert_includes response.body, CGI.escapeHTML(KvSession.incr_sql(KvSession::COUNTER_KEY))
    assert_select "#counter"
    assert_select "#rate-limit", text: /calls left/
  end

  test "POST /kv_sessions with a ttl stores a key that expires" do
    key = "ttl_test_#{SecureRandom.hex(4)}"
    post kv_sessions_path, params: { key: key, value: "short lived", ttl: 1 }
    assert_redirected_to kv_sessions_path
    assert_match(/expires in 1 seconds/, flash[:notice])

    # Poll with the query cache off: expiry is not a write, so a cached
    # read would keep answering that the key exists.
    KvSession.connection.uncached do
      deadline = Time.now + 10
      sleep 0.25 while KvSession.kv_exists?(key) && Time.now < deadline
      assert_nil KvSession.kv_get(key)
    end
  ensure
    KvSession.kv_delete(key)
  end

  test "POST /kv_sessions rejects a non-positive ttl" do
    post kv_sessions_path, params: { key: "ttl_bad", value: "v", ttl: 0 }
    assert_redirected_to kv_sessions_path
    assert_match(/positive/, flash[:alert])
    assert_nil KvSession.kv_get("ttl_bad")
  end

  test "POST /kv_sessions/hit increments the counter by one each time" do
    before = KvSession.kv_get(KvSession::COUNTER_KEY).to_i
    2.times { post hit_kv_sessions_path }
    assert_redirected_to kv_sessions_path
    assert_equal before + 2, KvSession.kv_get(KvSession::COUNTER_KEY).to_i
  end

  test "POST /kv_sessions/rate_check allows the budget, then blocks" do
    user = "rate_test_#{SecureRandom.hex(4)}"
    KvSession::RATE_LIMIT.times do |i|
      post rate_check_kv_sessions_path, params: { user: user }
      assert_match(/#{KvSession::RATE_LIMIT - i - 1} left/, flash[:notice])
    end

    post rate_check_kv_sessions_path, params: { user: user }
    assert_match(/rate limit exceeded/, flash[:alert])

    budget = KvSession.rate_remaining(user)
    assert_equal 0, budget["remaining"]
    assert_operator budget["resets_in_ms"], :>, 0

    post rate_reset_kv_sessions_path, params: { user: user }
    assert_equal KvSession::RATE_LIMIT, KvSession.rate_remaining(user)["remaining"]
  ensure
    KvSession.rate_reset!(user)
  end
end
