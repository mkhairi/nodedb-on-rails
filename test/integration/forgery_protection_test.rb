require "test_helper"

# The test environment turns forgery protection off. These tests turn it on,
# as development and production run it.
class ForgeryProtectionTest < ActionDispatch::IntegrationTest
  setup do
    skip_if_daemon_down!
    @key = "csrf#{SecureRandom.hex(3)}"
    @old = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
  end

  teardown do
    ActionController::Base.allow_forgery_protection = @old
    KvSession.kv_delete(@key)
  end

  test "a write with no token is refused and changes nothing" do
    post kv_sessions_path, params: { key: @key, value: "x" }
    assert_response :unprocessable_entity
    assert_nil KvSession.kv_get(@key)
  end

  test "a write with the token of a page goes through" do
    get new_kv_session_path
    token = css_select("meta[name=csrf-token]").first["content"]
    post kv_sessions_path, params: { key: @key, value: "x", authenticity_token: token }
    assert_response :redirect
    assert_equal "x", KvSession.kv_get(@key)
  end
end
