require "test_helper"

# Sparse vector page. NodeDB ranks the sparse_docs rows with sparse_score.
# The tests write docs with a t_sp_ id or title and remove them in teardown,
# one id per statement.
class SparseDocsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @ids = []
    skip_if_daemon_down!
  end

  teardown do
    @ids.each { |id| SparseDoc.where(id: id).delete_all rescue nil }
  end

  # A doc the test owns. Its id starts with t_sp_.
  def create_doc(title, body)
    id = "t_sp_#{SecureRandom.hex(4)}"
    @ids << id
    SparseDoc.create!(id: id, title: title, body: body)
  end

  test "GET /sparse_docs lists the docs beside the use case and the default search" do
    get sparse_docs_path
    assert_split detail: /Use case/
    weights = SparseDoc.parse_query(SparseDocsController::DEFAULT_QUERY)[:weights]
    assert_select "#search pre code", text: SparseDoc.search_sql(weights)
    assert_select "#list-pane .query-line code", text: SparseDoc::LIST_SQL
    assert_select "#query-vector code", text: SparseDoc.literal(weights)
    assert_select "#search tbody a[href^='/sparse_docs/']"
    assert_select "#list-pane > div a[data-turbo-frame=detail]", SparseDoc.count
    assert_select "#vocabulary .badge", count: SparseDoc::VOCABULARY.size
    refute_select ".alert"
  end

  test "the search is one top-level SELECT ordered by the score" do
    assert_equal "SELECT id, title, sparse_score(terms, '{0: 1.0}') AS score FROM sparse_docs ORDER BY score DESC LIMIT 5",
                 SparseDoc.search_sql({ 0 => 1.0 })
  end

  test "a query ranks docs by dot product and lists the unknown words" do
    strong = create_doc("t_sp_strong", "backup " * 9)
    weak   = create_doc("t_sp_weak", "backup " * 6 + "security")

    get sparse_docs_path, params: { q: "Backup backup zzqword security zzqword" }
    assert_response :success
    # backup appears twice in the query, so its weight is 2.0.
    weights = { SparseDoc::VOCABULARY["backup"] => 2.0, SparseDoc::VOCABULARY["security"] => 1.0 }
    assert_select "#query-vector code", text: SparseDoc.literal(weights)
    assert_includes response.body, CGI.escapeHTML(SparseDoc.search_sql(weights))
    # An unknown word is listed once, however often it appears.
    assert_equal 1, css_select("#ignored-words").first.text.scan("zzqword").size

    rows = css_select("#search tbody tr").map { |tr| tr.css("td").map { |td| td.text.strip } }
    assert_equal [ strong, weak ].map { |doc| sparse_doc_path(doc) }, css_select("#search tbody a").first(2).map { |a| a["href"] }
    assert_equal %w[1 2], rows.first(2).map(&:first)
    assert_equal %w[18.00 13.00], rows.first(2).map { |row| row[2] }
    bars = css_select("#search tbody td meter[aria-hidden=true]")
    assert_equal css_select("#search tbody tr").size, bars.size
    assert_equal %w[18.0 18.0], bars.first(2).map { |bar| bar["max"] }
    assert_equal %w[18.0 13.0], bars.first(2).map { |bar| bar["value"] }

    hits = SparseDoc.search(weights).select { |hit| @ids.include?(hit[:id]) }
    assert_equal [ strong.id, weak.id ], hits.map { |hit| hit[:id] }
    assert_in_delta 18.0, hits[0][:score], 1e-6
    assert_in_delta 13.0, hits[1][:score], 1e-6
  end

  test "a blank query or one with no vocabulary word runs no search" do
    get sparse_docs_path, params: { q: "   " }
    assert_response :success
    assert_select "#use-case pre code", count: 0
    assert_select "#search-hint"
    assert_select "#search table", count: 0
    refute_includes response.body, "sparse_score(terms"

    get sparse_docs_path, params: { q: "hello' OR '1'='1" }
    assert_response :success
    assert_select "#use-case pre code", count: 0
    assert_select "#search-hint"
    assert_select "#ignored-words", text: /hello/
    refute_includes response.body, "sparse_score(terms"
    refute_select ".alert"
  end

  test "POST /sparse_docs stores the computed terms and DELETE removes the doc" do
    marker = "t_sp_#{SecureRandom.hex(4)}"
    post sparse_docs_path, params: { sparse_doc: { title: "#{marker} notes", body: "rust cache cache unknownword", terms: "{99: 9.0}" } }
    doc = SparseDoc.find_by(title: "#{marker} notes")
    assert doc
    @ids << doc.id
    assert_redirected_to sparse_doc_path(doc)
    follow_redirect!
    assert_split detail: /Doc added/
    assert_select "#{row(sparse_doc_path(doc))}[aria-current=page]", 1
    # The terms param is ignored: the model counts the vocabulary words.
    assert_equal "{0: 1.0, 11: 2.0}", doc.terms
    assert_select "#terms code", text: doc.terms
    assert_select "#terms .badge", text: "cache x 2"
    assert_select "#detail form[data-turbo-frame=_top][data-turbo-confirm] button", text: "Delete"

    delete sparse_doc_path(doc.id)
    assert_redirected_to sparse_docs_path
    assert_nil SparseDoc.find_by(id: doc.id)
    follow_redirect!
    assert_split detail: /#{marker} notes deleted/

    delete sparse_doc_path(doc.id)
    assert_response :not_found
    assert_split detail: /#{doc.id}/
  end

  test "invalid input writes nothing and shows the errors beside the list" do
    get new_sparse_doc_path
    assert_split detail: /Add a doc/
    assert_select "#detail form[data-turbo-frame=_top] input[name='sparse_doc[title]']"
    total = SparseDoc.count
    bad = [
      [ { title: "  ", body: "rust" },                                      /Title can't be blank/ ],
      [ { title: "t_sp_" + "x" * SparseDoc::TITLE_MAX, body: "rust" },      /Title is too long \(maximum is #{SparseDoc::TITLE_MAX} characters\)/ ],
      [ { title: "t_sp_long_body", body: "rust " * SparseDoc::BODY_MAX },   /Body is too long \(maximum is #{SparseDoc::BODY_MAX} characters\)/ ]
    ]
    bad.each do |params, pattern|
      post sparse_docs_path, params: { sparse_doc: params }
      assert_response :unprocessable_entity
      assert_split detail: pattern
      assert_select "#list-pane [aria-current]", 0
    end
    assert_equal total, SparseDoc.count
  end

  test "an update re-indexes the doc and a doc with no vocabulary word stores an empty vector" do
    doc = create_doc("t_sp_update", "graph")
    graph = { SparseDoc::VOCABULARY["graph"] => 1.0 }
    sync  = { SparseDoc::VOCABULARY["sync"] => 1.0 }
    assert_includes SparseDoc.search(graph, limit: 50).map { |hit| hit[:id] }, doc.id

    doc.update!(body: "sync sync")
    assert_equal "{15: 2.0}", SparseDoc.find(doc.id).terms
    refute_includes SparseDoc.search(graph, limit: 50).map { |hit| hit[:id] }, doc.id
    assert_includes SparseDoc.search(sync, limit: 50).map { |hit| hit[:id] }, doc.id

    plain = create_doc("t_sp_plain", "nothing from the list")
    assert_equal "{}", SparseDoc.find(plain.id).terms
  end

  test "the model parses a query into vocabulary weights and builds a numeric literal" do
    parsed = SparseDoc.parse_query("Rust, rust; CACHE! foo'bar rust")
    assert_equal({ 0 => 3.0, 11 => 1.0 }, parsed[:weights])
    assert_equal %w[foo bar], parsed[:ignored]
    assert_equal "{0: 3.0, 11: 1.0}", SparseDoc.literal(parsed[:weights])
    assert_equal({ 0 => 3.0, 11 => 1.0 }, SparseDoc.parse_literal("{0: 3.0, 11: 1.0}"))
    assert_equal [ "rust x 3", "cache x 1" ], SparseDoc.term_labels(parsed[:weights])

    assert_raises(ArgumentError) { SparseDoc.literal({ "1; DROP" => 1.0 }) }
    assert_raises(ArgumentError) { SparseDoc.search_sql({ 0 => 1.0 }, table: "x; DROP") }

    # The query is capped at 200 characters: 40 copies of "rust ".
    assert_equal({ 0 => 40.0 }, SparseDoc.parse_query("rust " * 100)[:weights])
  end
end
