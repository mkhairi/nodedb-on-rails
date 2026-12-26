require "test_helper"

# Posts run on a document_strict collection + CREATE FULLTEXT INDEX.
class PostsControllerTest < ActionDispatch::IntegrationTest
  setup { skip_if_daemon_down! }

  test "the use case close link keeps the list filter and nothing else" do
    get posts_path, params: { pane: "about", q: "x", host: "evil.example", protocol: "javascript" }
    assert_select "#detail a[aria-label=Close][href=?]", posts_path(q: "x"), 1
  end

  test "GET /posts returns 200" do
    get posts_path
    assert_response :success
  end

  test "GET /posts/search with a query returns 200" do
    get search_posts_path, params: { q: "rails" }
    assert_response :success
  end

  def with_posts(*attributes)
    marker = "zq#{SecureRandom.hex(4)}"
    posts  = []
    attributes.each { |a| posts << Post.create!(topic: "t_#{marker}", **a, title: "#{marker} #{a[:title]}", body: a[:body].gsub("MARK", marker)) }
    yield marker, *posts
  ensure
    posts&.each { |post| Post.where(id: post.id).delete_all }
  end

  test "GET /posts shows the list beside the use case" do
    with_posts({ title: "one", body: "MARK" }) do |marker, one|
      get posts_path
      assert_response :success
      assert_split detail: /Use case/
      assert_select "#use-case pre code", minimum: 2
      assert_includes response.body, Post::TOPIC_FACETS_SQL
      assert_select "#facets option[value='t_#{marker}']", text: /1/
      assert_select row(post_path(one)), text: /#{one.title}/
    end
  end

  test "a search ranks the rows by BM25 score and combines with the topic" do
    with_posts({ title: "strong", body: "MARK MARK MARK" },
               { title: "weak", body: "MARK appears once in a much longer body about other things entirely" },
               { title: "other", body: "MARK in another topic", topic: "elsewhere" }) do |marker, strong, weak, other|
      rows = Post.fts_search(marker).to_a
      assert_equal [ strong.id, weak.id, other.id ].sort, rows.map(&:id).sort
      scores = rows.map(&:search_score)
      assert_equal scores.sort.reverse, scores
      assert_operator scores.first, :>, 0

      filter = { q: marker, topic: "t_#{marker}" }
      get search_posts_path, params: filter
      assert_response :success
      assert_equal [ strong, weak ].map { |post| post_path(post, filter) }.sort,
                   css_select("#list-pane a[href^='/posts/']").map { |a| a["href"] }.grep(/#{strong.id}|#{weak.id}|#{other.id}/).sort
      assert_select row(post_path(strong)), text: /bm25 \d+\.\d{3}/
      # A bar per hit, relative to the best score of the list.
      strong_bar, weak_bar = [ strong, weak ].map { |post| css_select("#{row(post_path(post, filter))} meter[aria-hidden=true][min='0']").first }
      assert_equal strong_bar["max"], strong_bar["value"]
      assert_operator weak_bar["value"].to_f, :<, weak_bar["max"].to_f
      assert_select "#list-pane .query-line code", text: Post.where(topic: "t_#{marker}").fts_search(marker).to_sql
      assert_select "#list-pane .query-line summary", text: /2 rows/
    end
  end

  test "an open hit shows its rank, its score and the marked terms" do
    with_posts({ title: "one", body: "<b>bold</b> & MARK here" }) do |marker, one|
      get post_path(one), params: { q: marker }
      assert_split detail: /1 of 1/
      assert_select "#{row(post_path(one))}[aria-current=page]", 1
      assert_select "#match", text: /bm25/i
      assert_select "#detail mark", text: marker
      # The body is text, so its markup is shown and not rendered.
      assert_select "#detail article b", 0
      assert_select "#detail article", text: /<b>bold<\/b> & #{marker} here/
      assert_select "#detail a[href='#{posts_path(q: marker)}'][aria-label=Close]"

      get post_path(one)
      assert_select "#match", 0
      assert_select "#detail mark", 0
    end
  end

  test "a fuzzy search forgives a typo and ranks the hits by score" do
    with_posts({ title: "fuzzy", body: "MARKxyzw MARKxyzw MARKxyzw" },
               { title: "faint", body: "MARKxyzw appears once in a much longer body about other things entirely" }) do |marker, one, faint|
      rows = Post.fts_search("#{marker}xyzv", fuzzy: true).to_a
      assert_equal [ one.id, faint.id ], rows.map(&:id)
      assert rows.all? { |post| post.search_score.positive? }, rows.map(&:search_score).inspect
      assert_operator rows.first.search_score, :>, rows.last.search_score

      get search_posts_path, params: { q: "#{marker}xyzv", fuzzy: "1" }
      assert_response :success
      assert_select row(post_path(one)), text: /fuzzy \d+\.\d{3}/
      assert_select "#list-pane", text: /bm25 \d/, count: 0
      assert_select "#list-pane meter", 2

      get posts_path, params: { q: "#{marker}xyzv" }
      assert_select row(post_path(one)), 0
      assert_select "#list-pane", text: /No post matches/
      assert_select "#list-pane a[href='#{posts_path(q: "#{marker}xyzv", fuzzy: 1)}']", text: /fuzzy/i
    end
  end

  test "GET /posts/search without a query shows every post" do
    get search_posts_path
    assert_response :success
    assert_split detail: /Use case/
  end

  test "an unknown id answers 404 beside the list" do
    get post_path("no-such-post")
    assert_response :not_found
    assert_split detail: /no-such-post/
  end

  test "create, update and delete keep the list and the filter" do
    marker = "zq#{SecureRandom.hex(4)}"
    get new_post_path
    assert_split detail: /New post/
    post posts_path, params: { post: { title: marker, body: "b", topic: marker } }
    record = Post.find_by(title: marker)
    assert_redirected_to post_path(record)
    get edit_post_path(record)
    assert_split detail: /Edit post/
    patch post_path(record, topic: marker), params: { post: { title: "#{marker} new" } }
    assert_redirected_to post_path(record, topic: marker)
    delete post_path(record)
    assert_redirected_to posts_path
    assert_nil Post.find_by(id: record.id)
  ensure
    Post.where(topic: marker).delete_all
  end
end
