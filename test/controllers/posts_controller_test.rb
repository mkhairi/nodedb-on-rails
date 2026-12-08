require "test_helper"

# Posts run on a document_strict collection + CREATE FULLTEXT INDEX.
class PostsControllerTest < ActionDispatch::IntegrationTest
  setup { skip_if_daemon_down! }

  test "GET /posts returns 200" do
    get posts_path
    assert_response :success
  end

  test "GET /posts/search with a query returns 200" do
    get search_posts_path, params: { q: "rails" }
    assert_response :success
  end

  test "GET /posts renders the use-case panel and topic facets" do
    get posts_path
    assert_response :success
    assert_select "#use-case pre code", minimum: 2
    assert_includes response.body, Post::TOPIC_FACETS_SQL
    assert_select "#facets a", minimum: 1
  end

  test "GET /posts/search ranks hits by BM25 score and filters by topic" do
    marker = "zq#{SecureRandom.hex(4)}"
    topic  = "t_#{marker}"
    strong = Post.create!(title: "#{marker} strong", topic: topic, body: "#{marker} #{marker} #{marker}")
    weak   = Post.create!(title: "#{marker} weak", topic: topic,
                          body: "#{marker} appears once in a much longer body about other things entirely")
    other  = Post.create!(title: "#{marker} other", topic: "elsewhere", body: "#{marker} in another topic")

    rows = Post.ranked_search(marker)
    assert_equal [strong.id, weak.id, other.id].sort, rows.map { |r| r["id"] }.sort
    scores = rows.map { |r| r["score"].to_f }
    assert_equal scores.sort.reverse, scores
    assert_operator scores.first, :>, 0

    get search_posts_path, params: { q: marker, topic: topic }
    assert_response :success
    assert_includes response.body, strong.title
    assert_includes response.body, weak.title
    refute_includes response.body, other.title
    assert_match(/BM25 score/, response.body)
    assert_includes response.body, CGI.escapeHTML(Post.ranked_search_sql(marker, topic: topic))
  ensure
    [strong, weak, other].compact.each(&:destroy)
  end

  test "GET /posts/search with fuzzy shows hits without a score column" do
    marker = "zq#{SecureRandom.hex(4)}"
    post_record = Post.create!(title: "#{marker} fuzzy", topic: "t_#{marker}", body: "#{marker}xyzw is in the body")

    get search_posts_path, params: { q: "#{marker}xyzv", fuzzy: "1" }
    assert_response :success
    assert_includes response.body, post_record.title
    assert_select "th", text: "BM25 score", count: 0

    get search_posts_path, params: { q: "#{marker}xyzw" }
    assert_select "th", text: "BM25 score", count: 1
  ensure
    post_record&.destroy
  end

  test "GET /posts/search without a query renders empty-state" do
    get search_posts_path
    assert_response :success
  end
end
