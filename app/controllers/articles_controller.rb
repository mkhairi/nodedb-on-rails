class ArticlesController < ApplicationController
  before_action :set_article, only: %i[show edit update destroy]

  def index
    @status   = params[:status].presence
    @section  = params[:section].presence
    @filter   = Article.workflow(status: @status, section: @section)
    @articles = @filter.to_a
    load_use_case
  end

  def show; end

  def new
    @article = Article.new
  end

  def create
    @article = Article.new(article_params)
    if @article.save
      redirect_to @article, notice: "Article created."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit; end

  def update
    if @article.update(article_params)
      redirect_to @article, notice: "Article updated."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @article.destroy
    redirect_to articles_path, notice: "Article deleted.", status: :see_other
  end

  def search
    @query = params[:q].to_s
    @articles = if @query.present?
      Article.where("title LIKE ?", "%#{@query}%").to_a
    else
      []
    end
    load_use_case
    render :index
  end

  private

  def set_article
    @article = Article.find(params[:id])
  end

  def article_params
    params.expect(article: %i[title body status section])
  end

  # Data behind the use-case panel and the workflow widgets.
  def load_use_case
    @filter      ||= Article.workflow
    @status_counts = Article.status_counts
    @sections      = Article.distinct.pluck(:section).compact.sort
    @schema        = Article.schema_rows
  end
end
