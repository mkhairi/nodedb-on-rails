require "test_helper"

# Row-level security demo: one shared rls_notes collection with a policy
# `owner = $auth.username`, a toolbar switcher between two demo users and
# the superuser "app" view. The demo users and their seed rows are
# provisioned on first visit and reused across runs.
class RlsControllerTest < ActionDispatch::IntegrationTest
  ALICE = "rls_alice".freeze
  BOB   = "rls_bob".freeze

  setup { skip_if_daemon_down! }

  test "GET /rls renders the use-case panel with the policy" do
    get rls_path
    assert_response :success
    assert_select "#use-case pre code", text: /CREATE RLS POLICY own_rows ON rls_notes/
  end

  test "GET /rls renders the split with a user switcher" do
    get rls_path
    assert_response :success
    assert_split detail: /Use case/
    assert_select "[role=group][aria-label='Connect as'] a", text: "Alice"
    assert_select "[role=group][aria-label='Connect as'] a", text: "Bob"
    assert_select "[role=group][aria-label='Connect as'] a", text: "App"
  end

  test "the default view shows the first user's rows, not the other user's" do
    get rls_path
    assert_response :success
    assert RlsNote.exists?(id: "seed-rls_bob-0"), "a foreign row must exist for exclusion to mean anything"
    assert_select "#list-pane", text: /Alice's private draft/
    assert_select "#list-pane", text: /Bob keeps his own list/, count: 0
    assert_select "#{row(rls_note_path('seed-rls_alice-0'))}", count: 1
    assert_select "#{row(rls_note_path('seed-rls_bob-0'))}", count: 0
  end

  test "switching to the other user shows that user's rows" do
    get rls_path(as: BOB)
    assert_response :success
    assert_select "#list-pane", text: /Bob keeps his own list/
    assert_select "#list-pane", text: /Alice's private draft/, count: 0
    assert_select "[role=group][aria-label='Connect as'] a[aria-current=true]", text: "Bob"
  end

  test "the app view bypasses the policy and shows every row" do
    get rls_path(as: "app")
    assert_response :success
    assert_select "#list-pane", text: /Alice's private draft/
    assert_select "#list-pane", text: /Bob keeps his own list/
    # The superuser view has no add form, and says it bypasses the policy.
    assert_select "#list-pane form", count: 0
    assert_select "#list-pane", text: /bypasses the policy/
  end

  test "an unknown user falls back to the default user" do
    get rls_path(as: "nobody")
    assert_response :success
    assert_select "[role=group][aria-label='Connect as'] a[aria-current=true]", text: "Alice"
  end

  test "a user adds a note and then reads it" do
    marker = "note #{SecureRandom.hex(3)}"
    post rls_notes_path(as: ALICE), params: { body: marker }
    assert_response :redirect
    follow_redirect!
    assert_select "#list-pane", text: /#{Regexp.escape(marker)}/
    # The row it wrote is owned by the connected user.
    assert RlsNote.where(owner: ALICE, body: marker).exists?
  end

  test "a note written by one user is not visible to the other" do
    marker = "secret #{SecureRandom.hex(3)}"
    post rls_notes_path(as: ALICE), params: { body: marker }
    assert RlsNote.where(owner: ALICE, body: marker).exists?, "the write must land for the exclusion to mean anything"
    get rls_path(as: BOB)
    assert_select "#list-pane", text: /#{Regexp.escape(marker)}/, count: 0
  end

  test "the use-case link keeps the selected user" do
    get rls_path(as: BOB, pane: "about")
    assert_response :success
    assert_select "#use-case", text: /rls_bob/
    assert_select "[role=group][aria-label='Connect as'] a[aria-current=true]", text: "Bob"
  end

  test "GET a note renders it in the detail pane" do
    get rls_note_path("seed-rls_alice-0", as: ALICE)
    assert_response :success
    assert_select "#detail", text: /Alice's private draft/
    assert_select "#detail .query-line summary", text: /#{ALICE}/
  end

  test "a note the user cannot see answers 404" do
    get rls_note_path("seed-rls_bob-0", as: ALICE)
    assert_response :not_found
  end

  test "an unknown pgwire port shows a message, and the app view still works" do
    RlsUser.ensure_demo!
    with_native_off_default_ports do
      [ -> { get rls_path(as: ALICE) }, -> { get rls_note_path("seed-rls_alice-0", as: ALICE) },
        -> { post rls_notes_path(as: ALICE), params: { body: "x" } } ].each do |request|
        request.call
        assert_response :service_unavailable
        assert_split detail: /Cannot open a session as #{ALICE}/
        assert_select "#detail pre", text: /Set NODEDB_PGWIRE_PORT/
      end
      get rls_path(as: "app")
      assert_response :success
    end
  end
end
