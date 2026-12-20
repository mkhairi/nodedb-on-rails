require "test_helper"

# KV engine page. A test that writes a key uses its own prefix and removes the
# key. The counter tests write the shared page-view counter.
class KvSessionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    skip_if_daemon_down!
    @prefix = "kvt#{SecureRandom.hex(3)}"
    @keys   = []
  end

  teardown { @keys.each { |key| KvSession.kv_delete(key) } }

  test "GET /kv_sessions shows the keys beside the use case, counter and budget" do
    write "#{@prefix}:a", "1"
    get kv_sessions_path
    assert_split detail: /Use case/
    assert_select "#use-case pre code", minimum: 4
    assert_includes response.body, CGI.escapeHTML(KvSession.incr_sql(KvSession::COUNTER_KEY))
    assert_select "#counter"
    assert_select "#rate-limit", text: /calls left/
    assert_select row(kv_session_path(key: "#{@prefix}:a")), 1
    assert_select "#sidebar a[aria-current=page]", count: 1, text: /KV Store/
  end

  test "the prefix filter narrows the list with query-only links that rows keep" do
    write "#{@prefix}:a", "1"
    write "other#{@prefix}", "2"
    get kv_sessions_path(prefix: @prefix)
    assert_select "#prefix-filter a[aria-current=page]", text: /#{@prefix}/
    assert_select "#prefix-filter a[href='?']", text: /All/
    assert_select "#prefix-filter a[href='?prefix=#{@prefix}']"
    assert_select "#{row(kv_session_path(key: "#{@prefix}:a"))}[href$='prefix=#{@prefix}']", 1
    assert_select row(kv_session_path(key: "other#{@prefix}")), 0
  end

  test "a key opens in the pane with its value, the forms and Delete" do
    key = "#{@prefix}:cfg/v1.json"
    write key, '{"a":1,"b":[2,3]}'
    get kv_session_path(key: key)
    assert_split detail: /#{Regexp.escape(key)}/
    assert_select "#{row(kv_session_path(key: key))}[aria-current=page]", 1
    assert_select "#detail [data-open]"
    assert_select "#value pre", text: /"b": \[\n/
    assert_select "#detail .query-line code", text: "SELECT key, value FROM \"kv_sessions\" WHERE key = '#{key}' LIMIT 1"
    assert_select "#overwrite form[data-turbo-frame=_top] input[name=key][value='#{key}']"
    assert_select "#overwrite label[for=overwrite-value]", 1
    assert_select "#overwrite textarea#overwrite-value[name=value]", 1
    assert_select "[id=value]", 1
    assert_select "form[action='#{key_path(key)}'][data-turbo-frame=_top] input[name=_method][value=delete]"
    refute_select "#counter-step"
  end

  test "a whole-number key steps up and down with KV_INCR" do
    key = "#{@prefix}:n"
    write key, "5"
    get kv_session_path(key: key)
    assert_select "#counter-step form[data-turbo-frame=_top]", 2

    post incr_kv_session_path(key: key), params: { by: "-1" }
    assert_redirected_to key_path(key)
    assert_equal "4", KvSession.kv_get(key)
    post incr_kv_session_path(key: key), params: { by: "7" }
    assert_equal "5", KvSession.kv_get(key) # any step but -1 counts as +1
  end

  test "a key that is not set shows the missing pane with the key" do
    get kv_session_path(key: "#{@prefix}:none")
    assert_response :not_found
    assert_split detail: /No key has this id/
    assert_select "#detail p code", text: "#{@prefix}:none"
  end

  test "the All count holds every key, and a prefix no key holds reads as All" do
    write "#{@prefix}:a", "1"
    write "plain#{@prefix}", "2"
    get kv_sessions_path(prefix: "none#{@prefix}")
    total = KvSession.count
    assert_select "#prefix-filter a[aria-current=page]", text: /All\s+#{total}/
    assert_select "#list-pane .query-line", text: /#{total} rows/
    assert_select row(kv_session_path(key: "plain#{@prefix}")), 1
  end

  test "a prefix link escapes the prefix, and a leading colon is no prefix" do
    write "#{@prefix}&50%:x", "1"
    write ":#{@prefix}", "2"
    get kv_sessions_path
    assert_select "#prefix-filter a[href='?#{{ prefix: "#{@prefix}&50%" }.to_query}']"
    assert_select "#prefix-filter a", text: /\A\s*\d/, count: 0
    get kv_sessions_path(prefix: "#{@prefix}&50%")
    assert_select "#prefix-filter a[aria-current=page]", text: /#{Regexp.escape("#{@prefix}&50%")}/
  end

  test "a key with a slash, dot or space round-trips through its URL" do
    key = "#{@prefix}:a/b c.d"
    write key, "x"
    assert_equal "/kv_sessions/#{@prefix}:a%2Fb%20c.d", kv_session_path(key: key)
    get kv_session_path(key: key)
    assert_select "#detail h2", text: key
    post incr_kv_session_path(key: "#{@prefix}:a/n")
    assert_redirected_to key_path("#{@prefix}:a/n")
    @keys << "#{@prefix}:a/n"
    assert_equal "1", KvSession.kv_get("#{@prefix}:a/n")
  end

  test "the new key form opens in the pane and targets the whole page" do
    write "#{@prefix}:a", "1"
    get new_kv_session_path(prefix: @prefix)
    assert_split detail: /Set a key/
    assert_select "#detail form[data-turbo-frame=_top] input[name=key][value='#{@prefix}:']"
  end

  test "POST /kv_sessions with a ttl stores a key that expires and opens it" do
    key = "#{@prefix}:ttl"
    @keys << key
    post kv_sessions_path, params: { key: key, value: "short lived", ttl: 1 }
    assert_redirected_to key_path(key)
    assert_match(/expires in 1 seconds/, flash[:notice])

    # Poll with the query cache off: expiry is not a write, so a cached
    # read keeps answering that the key exists.
    KvSession.connection.uncached do
      deadline = Time.now + 10
      sleep 0.25 while KvSession.kv_exists?(key) && Time.now < deadline
      assert_nil KvSession.kv_get(key)
    end
  end

  test "POST /kv_sessions refuses a blank key or a non-positive ttl and keeps the values" do
    { { key: " ", value: "v\nw", ttl: "" } => /Key required/, { key: "#{@prefix}:bad", value: "v\nw", ttl: "0" } => /positive/ }.each do |fields, message|
      post kv_sessions_path, params: fields
      assert_response :unprocessable_entity
      assert_split detail: /Set a key/
      assert_match message, response.body
      assert_select "#detail input[name=key][value='#{fields[:key]}']"
      assert_select "#detail textarea[name=value]", text: "v\nw"
    end
    assert_nil KvSession.kv_get("#{@prefix}:bad")
  end

  test "an overwrite keeps the key as typed, edge spaces included" do
    key = " #{@prefix}:pad "
    @keys << key
    post kv_sessions_path, params: { key: key, value: "x" }
    assert_redirected_to key_path(key)
    assert_equal "x", KvSession.kv_get(key)
    assert_nil KvSession.kv_get(key.strip)
  end

  test "DELETE /kv_sessions/:key removes the key and returns to the list" do
    key = "#{@prefix}:gone"
    write key, "x"
    delete kv_session_path(key: key)
    assert_redirected_to kv_sessions_path
    assert_response :see_other
    assert_nil KvSession.kv_get(key)
  end

  test "POST /kv_sessions/hit increments the counter by one each time" do
    before = KvSession.kv_get(KvSession::COUNTER_KEY).to_i
    2.times { post hit_kv_sessions_path }
    assert_redirected_to kv_sessions_path
    assert_equal before + 2, KvSession.kv_get(KvSession::COUNTER_KEY).to_i
  end

  test "the counter and budget buttons of the use case pane keep it open" do
    get kv_sessions_path(pane: "about")
    assert_select "#counter form[data-turbo-frame=_top] input[name=pane][value=about]", 1
    assert_select "#rate-limit form[data-turbo-frame=_top] input[name=pane][value=about]", 3

    post hit_kv_sessions_path, params: { pane: "about" }
    assert_redirected_to kv_sessions_path(pane: "about")
    post rate_reset_kv_sessions_path, params: { user: "u42", pane: "about" }
    assert_redirected_to kv_sessions_path(user: "u42", pane: "about")
  end

  test "the budget shows one slot per call and counts down to the reset" do
    user = "rate_test_#{SecureRandom.hex(4)}"
    get kv_sessions_path(user: user)
    assert_select "#rate-limit [data-slot]", KvSession::RATE_LIMIT
    assert_select "#rate-limit [data-slot=left]", KvSession::RATE_LIMIT
    assert_select "#rate-limit [data-controller=countdown]", 0

    2.times { KvSession.rate_check!(user) }
    get kv_sessions_path(user: user)
    assert_select "#rate-limit [data-slot=left]", KvSession::RATE_LIMIT - 2
    assert_select "#rate-limit [data-slot=spent]", 2
    assert_select "#rate-limit [data-controller=countdown] progress[max='#{KvSession::RATE_WINDOW}'][data-countdown-target=bar]", 1
  ensure
    KvSession.rate_reset!(user)
  end

  test "a key's pane reads it over each protocol on request" do
    key = "#{@prefix}:wire"
    write key, "over the wire"
    get kv_session_path(key: key)
    assert_select "#wire a[href='#{key_path(key, wire: 1)}']", text: /Read over each protocol/
    assert_select "#wire table", 0

    get key_path(key, wire: 1)
    assert_response :success
    %w[pgwire native RESP HTTP].each { |name| assert_select "#wire tbody tr th", text: name }
    assert_select "#wire tbody tr td", text: "same as Value", minimum: 3
    assert_select "#wire pre", text: /AUTH <user> <password>/
    assert_select "#wire", text: /Bearer ndb_…/
    assert_no_match(/ndb_[A-Za-z0-9_-]{11}\./, response.body)
    assert_select "#wire a[data-turbo-prefetch=false]"
  end

  test "a burst of calls lets the budget through and shows the refused ones" do
    user  = "rate_test_#{SecureRandom.hex(4)}"
    calls = "1" * KvSession::RATE_LIMIT + "0" * (KvSessionsController::BURST - KvSession::RATE_LIMIT)
    post rate_burst_kv_sessions_path, params: { user: user, pane: "about" }
    assert_redirected_to kv_sessions_path(user: user, burst: calls, pane: "about")
    assert_equal "#{KvSession::RATE_LIMIT} of #{KvSessionsController::BURST} calls allowed.", flash[:notice]
    follow_redirect!
    assert_select "#burst [data-call=allowed]", KvSession::RATE_LIMIT
    assert_select "#burst [data-call=refused]", KvSessionsController::BURST - KvSession::RATE_LIMIT

    get kv_sessions_path(burst: "12<b>")
    assert_select "#burst", 0
  ensure
    KvSession.rate_reset!(user)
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

  private

  def key_path(key, **params)
    kv_session_path(key: key, trailing_slash: true, **params)
  end

  def write(key, value)
    @keys << key
    KvSession.kv_set(key, value)
  end
end
