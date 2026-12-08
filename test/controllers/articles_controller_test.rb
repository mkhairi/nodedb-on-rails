require "test_helper"

class ArticlesControllerTest < ActionDispatch::IntegrationTest
  setup { skip_if_daemon_down! }

  test "GET / redirects/serves the articles index" do
    get root_path
    assert_response :success
    assert_match(/Articles/, response.body)
  end

  test "GET /articles returns 200 and renders the table" do
    get articles_path
    assert_response :success
    assert_match(/Articles/, response.body)
  end

  test "GET /articles/search renders the search form" do
    get search_articles_path
    assert_response :success
  end

  test "GET /articles renders the use-case panel, status counts and schema" do
    get articles_path
    assert_response :success
    assert_select "#use-case pre code", minimum: 3
    assert_includes response.body, Article::STATUS_COUNTS_SQL
    assert_select "#schema code", text: "status"
    assert_select "#workflow a", text: /published/
  end

  test "GET /articles?status= filters on the workflow columns" do
    marker = "wf_#{SecureRandom.hex(4)}"
    draft  = Article.create!(title: "#{marker} draft", body: "b", section: marker)
    review = Article.create!(title: "#{marker} review", body: "b", status: "review", section: marker)

    get articles_path, params: { status: "review", section: marker }
    assert_response :success
    assert_includes response.body, review.title
    refute_includes response.body, draft.title
    assert_equal "draft", Article.find(draft.id).status
  ensure
    [draft, review].compact.each(&:destroy)
  end

  test "POST /articles stores status and section" do
    title = "wf_post_#{SecureRandom.hex(4)}"
    post articles_path, params: { article: { title: title, body: "b", status: "published", section: "deploy" } }
    article = Article.find_by(title: title)
    assert_redirected_to article_path(article)
    assert_equal %w[published deploy], [article.status, article.section]
  ensure
    article&.destroy
  end

  test "GET /articles/search keeps the panel" do
    get search_articles_path, params: { q: "Quickstart" }
    assert_response :success
    assert_select "#use-case"
  end

  test "GET /articles/new shows the form" do
    get new_article_path
    assert_response :success
    assert_match(/title/i, response.body)
  end
end
