require "test_helper"

# CRDT collection page. A delete leaves its history in the collection state,
# so every write here enlarges the shared crdt_notes state. The model tests
# use throwaway CRDT collections that they drop. Notes a test writes on
# crdt_notes have a t_cn_ id or title and go in teardown, one id per statement.
class CrdtNotesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @ids    = []
    @tables = []
    skip_if_daemon_down!
  end

  teardown do
    @ids.each { |id| CrdtNote.where(id: id).delete_all rescue nil }
    @tables.each { |name| ActiveRecord::Base.connection.execute("DROP COLLECTION #{name} PURGE") rescue nil }
  end

  # A note on crdt_notes that the test owns. Its id starts with t_cn_.
  def create_note(title, body = "Body stays.")
    id = "t_cn_#{SecureRandom.hex(4)}"
    @ids << id
    CrdtNote.create!(id: id, title: title, body: body)
  end

  # A throwaway CRDT collection and a model bound to it.
  def throwaway_collection
    name = "test_crdt_#{SecureRandom.hex(4)}"
    @tables << name
    ActiveRecord::Base.connection.create_collection(name.to_sym, engine_options: { crdt: "true" }) do |t|
      t.column :id,    "TEXT PRIMARY KEY"
      t.column :title, :text
      t.column :body,  :text
    end
    klass = Class.new(ApplicationRecord) { def self.name = "TestCrdtNote" }
    klass.table_name  = name
    klass.primary_key = "id"
    [name, klass]
  end

  test "GET /crdt_notes renders the use-case panel, the state, the notes and the forms" do
    note = create_note("t_cn_render")
    get crdt_notes_path
    assert_response :success
    first = CrdtNote.listing.first
    assert_select "#use-case pre code", count: 3
    assert_includes response.body, CGI.escapeHTML(CrdtNote::LIST_SQL)
    assert_includes response.body, CGI.escapeHTML(CrdtNote.state_sql(first.id))
    assert_includes response.body, CGI.escapeHTML(CrdtNote.update_sql(first.id, "title", first.title))
    size = ActiveSupport::NumberHelper.number_to_delimited(CrdtNote.state_size(first.id))
    assert_select "#state-bytes", text: size
    assert_select "#notes input[name=value][value=?]", note.title
    assert_select "#notes form input[name=field][value=body]", minimum: 1
    assert_select "#add form"
    assert_select "#sidebar a[aria-current=page]", count: 1, text: /CRDT notes/
    refute_select ".alert"
  end

  test "PATCH changes only the named field and reports the state size around the write" do
    note   = create_note("t_cn_title")
    before = CrdtNote.state(note.id)

    patch crdt_note_path(note.id), params: { field: "title", value: "t_cn_title revised" }
    assert_redirected_to crdt_notes_path
    follow_redirect!
    assert_match(/\AUpdated title of #{note.id}\. State (grew from \d+ to|shrank from \d+ to|stayed at) \d+ bytes\.\z/, flash[:notice].to_s)
    note.reload
    assert_equal "t_cn_title revised", note.title
    assert_equal "Body stays.", note.body
    refute_equal before, CrdtNote.state(note.id)

    # The growth check runs on a throwaway collection: the shared demo state
    # keeps the history of every write for good.
    patch crdt_note_path(note.id), params: { field: "body", value: "Body edited." }
    follow_redirect!
    assert_match(/\AUpdated body of #{note.id}\. State (grew from \d+ to|shrank from \d+ to|stayed at) \d+ bytes\.\z/, flash[:notice].to_s)
    assert_equal ["t_cn_title revised", "Body edited."], note.reload.values_at(:title, :body)
  end

  test "an unchanged value sends no write and leaves the state as it is" do
    note   = create_note("t_cn_same")
    before = CrdtNote.state(note.id)
    patch crdt_note_path(note.id), params: { field: "title", value: "t_cn_same" }
    follow_redirect!
    assert_match(/No change to title of #{note.id}\. State stays at \d+ bytes\./, flash[:notice].to_s)
    assert_equal before, CrdtNote.state(note.id)
  end

  test "invalid input writes nothing and redirects with an alert" do
    note   = create_note("t_cn_invalid")
    before = CrdtNote.state(note.id)
    bad = [
      [note.id,      { field: "id", value: "x" },                                 /Field must be one of title, body/],
      [note.id,      { field: "title", value: "   " },                            /Title is required/],
      [note.id,      { field: "title", value: "x" * (CrdtNote::TITLE_MAX + 1) },  /Title must be at most #{CrdtNote::TITLE_MAX}/],
      [note.id,      { field: "body", value: "x" * (CrdtNote::BODY_MAX + 1) },    /Body must be at most #{CrdtNote::BODY_MAX}/],
      ["t_cn_nope",  { field: "title", value: "x" },                              /No note with id t_cn_nope/]
    ]
    bad.each do |id, params, pattern|
      patch crdt_note_path(id), params: params
      assert_redirected_to crdt_notes_path
      follow_redirect!
      assert_match pattern, flash[:alert].to_s
    end

    post crdt_notes_path, params: { title: " ", body: "x" }
    follow_redirect!
    assert_match(/Title is required/, flash[:alert].to_s)

    assert_equal %w[t_cn_invalid Body\ stays.], note.reload.attributes.values_at("title", "body")
    assert_equal before, CrdtNote.state(note.id)
  end

  test "POST adds a note with a server-made id and DELETE removes it" do
    marker = "t_cn_#{SecureRandom.hex(4)}"
    post crdt_notes_path, params: { title: "#{marker} cairn", body: "Rebuilt the cairn.", id: "client-id" }
    assert_redirected_to crdt_notes_path
    note = CrdtNote.find_by(title: "#{marker} cairn")
    assert note
    @ids << note.id
    assert_match(/\Anote-\h{8}\z/, note.id)
    follow_redirect!
    assert_match(/\AAdded #{note.id}\. State is \d+ bytes\.\z/, flash[:notice].to_s)

    delete crdt_note_path(note.id)
    assert_redirected_to crdt_notes_path
    follow_redirect!
    assert_match(/Deleted #{note.id}/, flash[:notice].to_s)
    assert_nil CrdtNote.find_by(id: note.id)
    assert_nil CrdtNote.state_size(note.id)

    delete crdt_note_path(note.id)
    follow_redirect!
    assert_match(/No note with id #{note.id}/, flash[:alert].to_s)
  end

  test "crdt_state returns one loro snapshot for the whole collection" do
    name, klass = throwaway_collection
    klass.create!(id: "a", title: "A", body: "first")
    klass.create!(id: "b", title: "B", body: "second")

    state = CrdtNote.state("a", table: name)
    assert state.start_with?("loro")
    assert_equal state, CrdtNote.state("b", table: name)

    # An edit through one note changes the state read through the other.
    klass.find("b").update!(body: "second, edited")
    refute_equal state, CrdtNote.state("a", table: name)

    # 400 hex characters grow the state by far more than the noise of a small edit.
    before = CrdtNote.state_size("a", table: name)
    klass.find("a").update!(body: "first #{SecureRandom.hex(200)}")
    assert_operator CrdtNote.state_size("a", table: name), :>, before

    klass.where(id: "b").delete_all
    assert_nil CrdtNote.state_size("b", table: name)
    assert_nil CrdtNote.state_size("missing", table: name)
    assert_operator CrdtNote.state_size("a", table: name), :>, 0
  end

  test "the model quotes inlined values and checks the field and the collection name" do
    assert_equal "UPDATE crdt_notes SET title = 'O''Neil' WHERE id = 'cn_01'", CrdtNote.update_sql("cn_01", "title", "O'Neil")
    assert_equal "SELECT crdt_state('crdt_notes', 'x''y')", CrdtNote.state_sql("x'y")
    assert_raises(ArgumentError) { CrdtNote.update_sql("cn_01", "id", "x") }
    assert_raises(ArgumentError) { CrdtNote.edit_field!("cn_01", "id", "x") }
    assert_raises(ArgumentError) { CrdtNote.state_sql("cn_01", table: "x'; DROP") }
  end
end
