require "test_helper"

# CRDT collection page. The model tests use throwaway CRDT collections that
# they drop. Notes a test writes on crdt_notes have a t_cn_ id or title and go
# in teardown, one id per statement.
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
    [ name, klass ]
  end

  STATE = /The state (grew from \d+ to|shrank from \d+ to|stayed at) \d+ bytes\.\z/

  def patch_field(note, field, value) = patch(crdt_note_path(note), params: { field: field, value: value })

  test "the list shows every note and the default pane shows the statements" do
    note = create_note("t_cn_list")
    get crdt_notes_path
    assert_response :success
    assert_split detail: /Field notes a survey crew edits/
    assert_select row(crdt_note_path(note)), text: /t_cn_list.*Body stays\..*#{note.id}/m
    assert_select "#list-pane .query-line code", text: CrdtNote.order(:id).limit(50).offset(0).to_sql
    first = CrdtNote.order(:id).first
    assert_equal [ CrdtNote.order(:id).limit(50).offset(0).to_sql, CrdtNote.state_sql(first.id), CrdtNote.update_sql(first.id, "title", first.title) ],
                 css_select("#use-case pre code").map(&:text)
    assert_select "#sidebar a[aria-current=page]", count: 1, text: /CRDT notes/
  end

  test "a note shows its state size and one form per field" do
    note = create_note("t_cn_show")
    get crdt_note_path(note)
    assert_response :success
    assert_split detail: /t_cn_show/
    assert_select "#{row(crdt_note_path(note))}[aria-current=page]", 1
    assert_select "#state-bytes", text: ActiveSupport::NumberHelper.number_to_delimited(CrdtNote.state_size(note.id))
    assert_select "#edit-title[data-turbo-frame=_top] input[name=value][value=t_cn_show]", 1
    assert_select "#edit-body textarea[name=value]", text: "Body stays."
    assert_select "#edit-title pre", text: CrdtNote.update_sql(note.id, "title", "t_cn_show")
    assert_select "#detail .query-line code", text: CrdtNote.state_sql(note.id)
  end

  test "a save changes only its field and reports the state size around it" do
    note   = create_note("t_cn_title")
    before = CrdtNote.state(note.id)

    patch_field(note, "title", " t_cn_title revised ")
    assert_redirected_to crdt_note_path(note)
    assert_match(/\AUpdated the title\. #{STATE}/, flash[:notice])
    assert_equal [ "t_cn_title revised", "Body stays." ], note.reload.values_at(:title, :body)
    refute_equal before, CrdtNote.state(note.id)

    patch_field(note, "body", "Body edited.")
    assert_match(/\AUpdated the body\. #{STATE}/, flash[:notice])
    assert_equal [ "t_cn_title revised", "Body edited." ], note.reload.values_at(:title, :body)
    follow_redirect!
    assert_split detail: /Updated the body/
  end

  test "an unchanged value sends no write and leaves the state as it is" do
    note   = create_note("t_cn_same")
    before = CrdtNote.state(note.id)
    patch_field(note, "title", "t_cn_same")
    assert_match(/\ANo change to the title, so no UPDATE\. The state stays at \d+ bytes\.\z/, flash[:notice])
    assert_equal before, CrdtNote.state(note.id)
  end

  test "an invalid value writes nothing and shows the error beside the list" do
    note   = create_note("t_cn_invalid")
    before = CrdtNote.state(note.id)
    { "title" => [ "   ", "x" * (CrdtNote::TITLE_MAX + 1) ], "body" => [ "x" * (CrdtNote::BODY_MAX + 1), "a\0b" ] }.each do |field, values|
      values.each do |value|
        patch_field(note, field, value)
        assert_response :unprocessable_entity
        assert_split detail: /1 error.*#{field.capitalize}/m
        # The heading keeps the stored title, the field keeps the typed text.
        assert_select "#detail h2", text: "t_cn_invalid"
        assert_select "#edit-#{field} [name=value][aria-invalid=true]", 1
        assert_select "#edit-title input[value=?]", value if field == "title" && value.strip.present?
      end
    end

    patch_field(note, "id", "x")
    assert_redirected_to crdt_note_path(note)
    assert_match(/Field must be one of title, body/, flash[:alert])

    assert_equal [ "t_cn_invalid", "Body stays." ], note.reload.values_at(:title, :body)
    assert_equal before, CrdtNote.state(note.id)
  end

  test "a note that another request deletes during the edit answers 404" do
    note = create_note("t_cn_race")
    edit = CrdtNote.method(:edit_field!)
    CrdtNote.define_singleton_method(:edit_field!) { |id, *rest| find(id).destroy && edit.call(id, *rest) }
    patch_field(note, "title", "t_cn_race edited")
    assert_response :not_found
    assert_split detail: /No note has this id/

    CrdtNote.define_singleton_method(:edit_field!) { |*| { changed: true, before: 1, after: nil } }
    patch_field(create_note("t_cn_race"), "title", "t_cn_race edited")
    assert_response :not_found
  ensure
    CrdtNote.define_singleton_method(:edit_field!, edit)
  end

  test "a new note gets an id from the server and a delete removes it" do
    get new_crdt_note_path
    assert_split detail: /New note/

    marker = "t_cn_#{SecureRandom.hex(4)}"
    post crdt_notes_path, params: { crdt_note: { title: marker, body: "Rebuilt the cairn.", id: "client-id" } }
    note = CrdtNote.find_by(title: marker)
    assert note
    @ids << note.id
    assert_match(/\Anote-\h{8}\z/, note.id)
    assert_redirected_to crdt_note_path(note)

    delete crdt_note_path(note)
    assert_redirected_to crdt_notes_path
    assert_nil CrdtNote.find_by(id: note.id)
    assert_nil CrdtNote.state_size(note.id)
  end

  test "an invalid new note keeps the typed text" do
    post crdt_notes_path, params: { crdt_note: { title: " ", body: "typed" } }
    assert_response :unprocessable_entity
    assert_split detail: /1 error/
    assert_select "#note-form textarea", text: "typed"
  end

  test "an unknown id answers 404 beside the list" do
    get crdt_note_path("t_cn_nope")
    assert_response :not_found
    assert_split detail: /No note has this id/
    patch crdt_note_path("t_cn_nope"), params: { field: "title", value: "x" }
    assert_response :not_found
    delete crdt_note_path("t_cn_nope")
    assert_response :not_found
  end

  test "crdt_state returns the loro snapshot of one note" do
    name, klass = throwaway_collection
    klass.create!(id: "a", title: "A", body: "first")
    klass.create!(id: "b", title: "B", body: "second")

    state = CrdtNote.state("a", table: name)
    assert state.start_with?("loro")
    other = CrdtNote.state("b", table: name)
    refute_equal state, other

    # An edit of one note changes its own state and not the other one.
    klass.find("b").update!(body: "second, edited")
    refute_equal other, CrdtNote.state("b", table: name)
    assert_equal state, CrdtNote.state("a", table: name)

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
