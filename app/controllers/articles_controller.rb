class ArticlesController < ApplicationController
  layout "split"

  # Every page shows the list beside the detail pane.
  before_action :load_list
  before_action :set_article, only: %i[show edit update destroy]
  # LIVE SELECT pushes changes to the list. The listener starts on first view.
  before_action -> { @live = LiveSelect.start(Article.table_name) }

  def index
    @schema = Article.schema_rows
  end

  # Kept for old links: the list itself takes ?q=.
  def search
    index
    render :index
  end

  def show
    @schema = Article.schema_rows
  end

  def new
    @article = Article.new
  end

  def create
    @article = Article.new(article_params)
    if @article.save
      redirect_to article_path(@article, @filter), notice: "Article created."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit; end

  def update
    if @article.update(article_params)
      redirect_to article_path(@article, @filter), notice: "Article updated."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @article.destroy
    redirect_to articles_path(@filter), notice: "Article deleted.", status: :see_other
  end

  private

  def set_article
    @article = Article.find_by(id: params[:id].to_s)
    render_missing Article, "article", back: articles_path(@filter) unless @article
  end

  def article_params
    params.expect(article: %i[title body status section])
  end

  # @filter goes into every list link, so it survives a click and a reload.
  def load_list
    @filter        = params.permit(:status, :section, :q).to_h.compact_blank.symbolize_keys
    @articles      = paginate(Article.workflow(**@filter), path: articles_path(@filter))
    return render_list_page if @list_page

    @status_counts = Article.status_counts
    @sections      = Article.distinct.pluck(:section).compact_blank.sort
  end
end
