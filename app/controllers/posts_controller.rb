class PostsController < ApplicationController
  layout "split"

  # Every page shows the list beside the detail pane.
  before_action :load_list
  before_action :set_post, only: %i[show edit update destroy]

  def index; end

  # Kept for old links: the list itself takes ?q=.
  def search
    render :index
  end

  def show
    @rank = @posts.index(@post) if @filter[:q]
  end

  def new;  @post = Post.new;  end
  def edit; end

  def create
    @post = Post.new(post_params)
    if @post.save
      redirect_to post_path(@post, @filter), notice: "Post created."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def update
    if @post.update(post_params)
      redirect_to post_path(@post, @filter), notice: "Post updated."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @post.destroy
    redirect_to posts_path(@filter), notice: "Post deleted.", status: :see_other
  end

  private

  # @filter goes into every list link, so it survives a click and a reload.
  def load_list
    @filter = params.permit(:q, :topic, :fuzzy).to_h.compact_blank.symbolize_keys
    @fuzzy  = @filter[:fuzzy] == "1"
    @filter.delete(:fuzzy) unless @fuzzy
    @facets = Post.topic_facets
    scope  = @filter[:topic] ? Post.where(topic: @filter[:topic]) : Post.all
    search = scope.fts_search(@filter[:q] || "database index", fuzzy: @fuzzy, limit: 20)
    # The use case shows the search SQL even before the first search.
    @search_sql = search.to_sql
    # A ranked search is one page: NodeDB cannot skip rows of a ranking.
    list        = @filter[:q] ? search : paginate(scope.order(:title, :id), path: posts_path(@filter))
    @list_sql   = list.to_sql
    @posts      = list.load
    render_list_page
  end

  def set_post
    @post = Post.find_by(id: params[:id].to_s)
    render_missing Post, "post", back: posts_path(@filter) unless @post
  end

  def post_params
    params.expect(post: %i[title body topic])
  end
end
