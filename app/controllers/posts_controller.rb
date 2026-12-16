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
    # The use case shows the search SQL even before the first search.
    @search_sql = Post.ranked_search_sql(@filter[:q] || "database index", topic: @filter[:topic], fuzzy: @fuzzy)
    @list_sql   = @filter[:q] ? @search_sql : Post.where(@filter.slice(:topic)).order(:title).to_sql
    @posts      = Post.find_by_sql(@list_sql)
  end

  def set_post
    @post = Post.find_by(id: params[:id].to_s)
    render_missing "post", back: posts_path(@filter), sql: Post.where(id: params[:id].to_s).limit(1).to_sql unless @post
  end

  def post_params
    params.expect(post: %i[title body topic])
  end
end
