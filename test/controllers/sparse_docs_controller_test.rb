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

  test "GET /sparse_docs renders the use-case panel, the default search, the docs and the forms" do
    get sparse_docs_path
    assert_response :success
    weights = SparseDoc.parse_query(SparseDocsController::DEFAULT_QUERY)[:weights]
    assert_select "#use-case pre code", count: 2
    assert_includes response.body, CGI.escapeHTML(SparseDoc.search_sql(weights))
    assert_includes response.body, CGI.escapeHTML(SparseDoc::LIST_SQL)
    assert_select "#query-vector code", text: SparseDoc.literal(weights)
    assert_select "#search table"
    assert_select "#docs table"
    assert_select "#add form"
    assert_select "#vocabulary .badge", count: SparseDoc::VOCABULARY.size
    assert_select "#sidebar a[aria-current=page]", count: 1, text: /Sparse search/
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
    assert_equal [strong.id, weak.id], rows.first(2).map(&:last)
    assert_equal %w[1 2], rows.first(2).map(&:first)
    assert_equal %w[18.00 13.00], rows.first(2).map { |row| row[2] }

    hits = SparseDoc.search(weights).select { |hit| @ids.include?(hit[:id]) }
    assert_equal [strong.id, weak.id], hits.map { |hit| hit[:id] }
    assert_in_delta 18.0, hits[0][:score], 1e-6
    assert_in_delta 13.0, hits[1][:score], 1e-6
  end

  test "a blank query or one with no vocabulary word runs no search" do
    get sparse_docs_path, params: { q: "   " }
    assert_response :success
    assert_select "#use-case pre code", count: 1
    assert_select "#search-hint"
    assert_select "#search table", count: 0
    refute_includes response.body, "sparse_score(terms"

    get sparse_docs_path, params: { q: "hello' OR '1'='1" }
    assert_response :success
    assert_select "#use-case pre code", count: 1
    assert_select "#search-hint"
    assert_select "#ignored-words", text: /hello/
    refute_includes response.body, "sparse_score(terms"
    refute_select ".alert"
  end

  test "POST /sparse_docs stores the computed terms and DELETE removes the doc" do
    marker = "t_sp_#{SecureRandom.hex(4)}"
    post sparse_docs_path, params: { title: "#{marker} notes", body: "rust cache cache unknownword", terms: "{99: 9.0}" }
    assert_redirected_to sparse_docs_path
    doc = SparseDoc.find_by(title: "#{marker} notes")
    assert doc
    @ids << doc.id
    follow_redirect!
    assert_match(/Added #{doc.id}/, flash[:notice].to_s)
    # The terms param is ignored: the model counts the vocabulary words.
    assert_equal "{0: 1.0, 11: 2.0}", doc.terms
    assert_select "#docs code", text: doc.terms

    delete sparse_doc_path(doc.id)
    assert_redirected_to sparse_docs_path
    follow_redirect!
    assert_match(/Deleted #{doc.id}/, flash[:notice].to_s)
    assert_nil SparseDoc.find_by(id: doc.id)

    delete sparse_doc_path(doc.id)
    assert_redirected_to sparse_docs_path
    follow_redirect!
    assert_match(/No doc with id #{doc.id}/, flash[:alert].to_s)
  end

  test "invalid input writes nothing and redirects with an alert" do
    total = SparseDoc.count
    bad = [
      [{ title: "  ", body: "rust" },                                      /Title is required/],
      [{ title: "t_sp_" + "x" * SparseDoc::TITLE_MAX, body: "rust" },      /Title must be at most #{SparseDoc::TITLE_MAX}/],
      [{ title: "t_sp_long_body", body: "rust " * SparseDoc::BODY_MAX },   /Body must be at most #{SparseDoc::BODY_MAX}/]
    ]
    bad.each do |params, pattern|
      post sparse_docs_path, params: params
      assert_redirected_to sparse_docs_path
      follow_redirect!
      assert_match pattern, flash[:alert].to_s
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
    assert_equal ["rust x 3", "cache x 1"], SparseDoc.term_labels(parsed[:weights])

    assert_raises(ArgumentError) { SparseDoc.literal({ "1; DROP" => 1.0 }) }
    assert_raises(ArgumentError) { SparseDoc.search_sql({ 0 => 1.0 }, table: "x; DROP") }

    # The query is capped at 200 characters: 40 copies of "rust ".
    assert_equal({ 0 => 40.0 }, SparseDoc.parse_query("rust " * 100)[:weights])
  end
end
