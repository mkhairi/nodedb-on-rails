require "test_helper"

# Multi-tenancy demo: provisioning DDL over the superuser connection,
# tenant-scoped work through a per-request tenant session. A fixed
# tenant is reused across runs — provision-only, no retire (tenants
# become undroppable once their built-in admin inherits ownership).
class TenantsControllerTest < ActionDispatch::IntegrationTest
  NAME = "test_tenant".freeze

  setup { skip_if_daemon_down! }

  test "GET /tenants renders the use-case panel" do
    get tenants_path
    assert_response :success
    assert_select "#use-case pre code", text: /CREATE TENANT acme_corp/
  end

  test "GET /tenants renders" do
    get tenants_path
    assert_response :success
    assert_split detail: /Use case/
    assert_select "#list-pane form[data-turbo-frame=_top] input[name=name]"
  end

  # The default tenant serves every other page, so the scale is the busiest
  # listed tenant.
  test "the list draws a bar of requests per tenant, scaled to the busiest listed tenant" do
    post tenants_path, params: { name: NAME }
    get tenant_path(NAME)
    # The requests of one test share a query cache. The tenant's own session does not clear it.
    ActiveRecord::Base.connection.clear_query_cache
    get tenants_path
    bars = css_select("#list-pane meter[aria-hidden=true]")
    assert_operator bars.size, :>=, 1
    assert_equal [ bars.map { |bar| bar["value"].to_i }.max.to_s ], bars.map { |bar| bar["max"] }.uniq
    assert_select "#list-pane a[href=?] meter", tenant_path(NAME), 1
  end

  # The native transport returns SHOW TENANTS counts as text, and "9" sorts
  # above "10" as text.
  test "request counts that arrive as text scale as numbers" do
    ids = [ NAME, "test_tenant_two" ]
    ids.each { |name| post tenants_path, params: { name: name } }
    counters = { ids[0] => { "total_requests" => "9" }, ids[1] => { "total_requests" => "10" } }
    TenantsController.class_eval do
      alias_method :real_safe_counters, :safe_counters
      define_method(:safe_counters) { counters }
    end
    get tenants_path
    assert_equal %w[10], css_select("#list-pane meter").map { |bar| bar["max"] }.uniq
  ensure
    TenantsController.class_eval do
      next unless private_method_defined?(:real_safe_counters, false)

      alias_method :safe_counters, :real_safe_counters
      private :safe_counters
      remove_method :real_safe_counters
    end
  end

  test "provision (or reuse) and isolated playground" do
    post tenants_path, params: { name: NAME }
    assert_response :redirect
    tenant = Tenant.find_by(id: NAME)
    assert tenant, "tenant should exist after create"

    get tenant_path(NAME)
    assert_response :success
    # Isolation proof panel must show the tenant-side failure. Upstream
    # wording varies by build: older "table not found", current
    # 'collection "articles" does not exist'.
    assert_match(/table not found: articles|collection (&quot;|")articles(&quot;|") does not exist/, response.body)

    assert_split detail: /Blocked, as expected/
    assert_select "#{row(tenant_path(NAME))}[aria-current=page]", text: /t_#{NAME}/
    assert_select "#detail .query-line code", text: TenantSession::NOTES_SQL
    assert_select "#detail .query-line summary", text: /t_#{NAME}/

    marker = "note #{SecureRandom.hex(3)}"
    post add_note_tenant_path(NAME), params: { body: marker }
    follow_redirect!
    assert_match(marker, response.body)
  end

  test "an unknown tenant answers 404 beside the list" do
    get tenant_path("no_such_tenant")
    assert_response :not_found
    assert_split detail: /no_such_tenant/
    post add_note_tenant_path("no_such_tenant"), params: { body: "x" }
    assert_response :not_found
  end

  test "a flash that lands on a tenant session error shows as a toast" do
    Tenant.find_or_provision!(NAME)
    post add_note_tenant_path(NAME), params: { body: "flash check" }
    failing_connection(1) { get tenant_path(NAME) }
    assert_response :service_unavailable
    assert_match %r{<turbo-stream action="append" target="toaster"><template>.*Note written inside tenant.*</template>}m, response.body
    assert_select "turbo-stream[action=append][target=toaster]", 1
  end

  # A lost connection also makes the isolation query fail, so it must
  # not count as proof. The page opens three connections.
  [ 1, 3 ].each do |failing|
    test "connection #{failing} of a tenant page that fails is an error, not an isolation proof" do
      Tenant.find_or_provision!(NAME)
      failing_connection(failing) { get tenant_path(NAME) }
      assert_response :service_unavailable
      assert_split detail: /Cannot open a session as t_#{NAME}/
      assert_select "#detail", text: /connection refused/
      assert_select "#detail", text: /Blocked, as expected/, count: 0
      assert_select row(tenant_path(NAME))
    end
  end

  test "a bad or unknown pgwire port shows a message" do
    Tenant.find_or_provision!(NAME)
    [ nil, "abc" ].each do |port|
      with_native_off_default_ports(pgwire_port: port) do
        [ -> { get tenant_path(NAME) }, -> { post add_note_tenant_path(NAME), params: { body: "x" } } ].each do |request|
          request.call
          assert_response :service_unavailable
          assert_split detail: /Cannot open a session as t_#{NAME}/
          assert_select "#detail pre", text: /Set NODEDB_PGWIRE_PORT/
        end
      end
    end
  end

  test "rejects invalid tenant names" do
    post tenants_path, params: { name: "Bad Name; DROP" }
    assert_redirected_to tenants_path
    assert_match(/Failed/, flash[:alert])
    assert_nil Tenant.find_by(id: "bad name; drop")
  end

  private

  def failing_connection(number)
    calls = 0
    TenantSession.class_eval do
      alias_method :real_connect, :connect_with_retry
      define_method(:connect_with_retry) do |**|
        (calls += 1) == number ? raise(PG::ConnectionBad, "connection refused") : real_connect
      end
    end
    yield
  ensure
    TenantSession.class_eval do
      alias_method :connect_with_retry, :real_connect
      private :connect_with_retry
      remove_method :real_connect
    end
  end
end
