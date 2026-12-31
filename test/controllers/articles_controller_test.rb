require "test_helper"

class ArticlesControllerTest < ActionDispatch::IntegrationTest
  setup { skip_if_daemon_down! }

  test "GET / redirects/serves the articles index" do
    get root_path
    assert_response :success
    assert_match(/Articles/, response.body)
  end

  def item(article) = "#list-pane a[href^='#{article_path(article)}']"

  def with_articles(*attributes)
    marker   = "wf_#{SecureRandom.hex(4)}"
    articles = attributes.map { |a| Article.create!(body: "Body of #{a[:title]}", section: marker, **a, title: "#{marker} #{a[:title]}") }
    yield marker, *articles
  ensure
    articles&.each { |a| Article.where(id: a.id).delete_all }
  end

  test "GET /articles shows the list beside the use case" do
    with_articles({ title: "one" }) do |_marker, one|
      get articles_path
      assert_response :success
      assert_split detail: /Use case/
      assert_select item(one), text: /#{one.title}/
      assert_select "#{item(one)}[data-turbo-frame=detail]"
      assert_select "#list-pane a[data-turbo-frame=detail][aria-current]", 0
    end
  end

  test "GET /articles/:id keeps the list and marks the open article" do
    with_articles({ title: "one" }, { title: "two" }) do |_marker, one, two|
      get article_path(one)
      assert_response :success
      assert_split detail: /#{one.body}/
      assert_select "#{item(one)}[aria-current=page]"
      assert_select item(two)
      assert_select "#list-pane a[data-turbo-frame=detail][aria-current]", 1
      assert_select "#sidebar a[aria-current=page][href='#{articles_path}']", 1
      assert_select "#use-case", 0
      assert_select "#detail form[action='#{article_path(one)}'][data-turbo-frame=_top] button", text: /Delete/
    end
  end

  test "the filter follows the reader into an article and back" do
    with_articles({ title: "one" }, { title: "two", status: "review" }) do |marker, one, two|
      filter = { status: "review", section: marker, q: marker }
      get articles_path, params: filter
      assert_select "#list-pane a[href='#{article_path(two, filter)}']"
      assert_select item(one), 0

      get article_path(two), params: filter
      assert_select item(two)
      assert_select item(one), 0
      assert_select "#detail a[href='#{articles_path(filter)}'][aria-label=Close]"
    end
  end

  test "an article outside the filter still opens" do
    with_articles({ title: "one" }) do |marker, one|
      get article_path(one), params: { status: "review", section: marker }
      assert_response :success
      assert_split detail: /#{one.body}/
      assert_select item(one), 0
    end
  end

  test "an unknown id answers 404 beside the list" do
    get article_path("no-such-article")
    assert_response :not_found
    assert_split detail: /no-such-article/

    [ -> { get edit_article_path("no-such-article") },
     -> { patch article_path("no-such-article"), params: { article: { title: "x" } } },
     -> { delete article_path("no-such-article") },
     -> { get "/articles/no-such-article.json" } ].each do |request|
      request.call
      assert_response :not_found
    end
  end

  test "a filter that is not a string is ignored" do
    get articles_path, params: { status: [ "review" ], q: { a: "b" } }
    assert_response :success
    assert_select "#workflow a[aria-current=page]", text: /All/
  end

  test "a write keeps the filter" do
    with_articles({ title: "one" }) do |marker, one|
      filter = { section: marker }
      patch article_path(one, filter), params: { article: { title: "#{marker} new" } }
      assert_redirected_to article_path(one, filter)
      delete article_path(one, filter)
      assert_redirected_to articles_path(filter)
    end
  end

  # Below lg the CSS shows the detail pane only if it holds [data-open].
  test "an open pane is marked for small screens, the use case only on request" do
    with_articles({ title: "one" }) do |_marker, one|
      [ article_path(one), edit_article_path(one), new_article_path, articles_path(pane: "about") ].each do |path|
        get path
        assert_select "#detail [data-open]", 1, path
      end
      get articles_path
      assert_select "#detail [data-open]", 0
    end
  end

  test "the use case close link keeps the list filter and nothing else" do
    get articles_path, params: { pane: "about", q: "x", host: "evil.example", protocol: "javascript" }
    assert_select "#detail a[aria-label=Close][href=?]", articles_path(q: "x"), 1
  end

  test "each pane ends in the SQL that painted it" do
    with_articles({ title: "one" }) do |marker, one|
      get article_path(one), params: { section: marker }
      assert_select "#list-pane .query-line code", text: Article.workflow(section: marker).limit(50).offset(0).to_sql
      assert_select "#list-pane .query-line summary", text: /1 row/
      assert_select "#detail .query-line code", text: Article.where(id: one.id).limit(1).to_sql
    end
  end

  test "the forms open in the detail pane, and an invalid one keeps the list" do
    with_articles({ title: "one" }) do |_marker, one|
      [ new_article_path, edit_article_path(one) ].each do |path|
        get path
        assert_response :success
        assert_split detail: /Title/
        assert_select "#detail form[data-turbo-frame=_top] input[name='article[title]']"
      end
      patch article_path(one), params: { article: { title: "" } }
      assert_response :unprocessable_entity
      assert_split detail: /Title can't be blank/
      assert_select item(one)
      post articles_path, params: { article: { title: "" } }
      assert_response :unprocessable_entity
      assert_split detail: /Title can't be blank/
      assert_select "#sidebar a[aria-current=page][href='#{articles_path}']", 1
      assert_select "#detail .field > input[aria-invalid=true][name='article[title]']", 1
    end
  end

  test "DELETE removes the row from the list" do
    with_articles({ title: "one" }, { title: "two" }) do |_marker, one, two|
      delete article_path(one)
      follow_redirect!
      assert_select item(one), 0
      assert_select item(two)
      # One toast for the page. The toaster is outside both panes, so every width shows it.
      assert_select "#toaster", 1
      assert_select "turbo-stream[action=append][target=toaster]", 1
      assert_match %r{<template>.*Article deleted.*</template>}m, response.body
      assert_select "#detail .alert, #list-pane .alert", text: /Article deleted/, count: 0
    end
  end

  test "a flash that lands on a missing article shows as a toast" do
    with_articles({ title: "gone" }) do |_marker, gone|
      delete article_path(gone)
      get article_path(gone)
      assert_response :not_found
      assert_match %r{<turbo-stream action="append" target="toaster"><template>.*Article deleted.*</template>}m, response.body
      assert_select "turbo-stream[action=append][target=toaster]", 1
    end
  end

  test "GET /articles/search without a query returns 200" do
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
    [ draft, review ].compact.each(&:destroy)
  end

  test "POST /articles stores status and section" do
    title = "wf_post_#{SecureRandom.hex(4)}"
    post articles_path, params: { article: { title: title, body: "b", status: "published", section: "deploy" } }
    article = Article.find_by(title: title)
    assert_redirected_to article_path(article)
    assert_equal %w[published deploy], [ article.status, article.section ]
  ensure
    article&.destroy
  end

  test "GET /articles/search filters the list and keeps the panel" do
    with_articles({ title: "one" }, { title: "two" }) do |_marker, one, two|
      get search_articles_path, params: { q: one.title }
      assert_response :success
      assert_select "#use-case"
      assert_select item(one)
      assert_select item(two), 0
    end
  end

  test "GET /articles/new shows the form" do
    get new_article_path
    assert_response :success
    assert_match(/title/i, response.body)
  end

  test "GET /articles shows the live indicator, or why it is off" do
    LiveSelect.enabled = true
    get articles_path
    assert_response :success
    assert_select "#live-select code", text: "LIVE SELECT * FROM articles"
    if LiveSelect.pg_params
      assert_select "turbo-cable-stream-source"
      assert_select "#live-articles[data-controller=live-list]"
    else
      assert_select "turbo-cable-stream-source", count: 0
      assert_select "#live-articles", text: /NODEDB_PGWIRE_PORT/
    end
  ensure
    LiveSelect.enabled = false
    LiveSelect.stop
  end
end
