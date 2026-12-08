class PostsController < ApplicationController
  before_action :set_post, only: %i[show edit update destroy]

  def index
    @query  = params[:q].to_s
    @topic  = params[:topic].presence
    @fuzzy  = params[:fuzzy] == "1"
    @hits   = []
    @facets = Post.topic_facets
    @posts  = (@topic ? Post.where(topic: @topic) : Post.all).to_a
    # The panel shows the search SQL even before the first search.
    @search_sql = Post.ranked_search_sql(@query.presence || "database index", topic: @topic, fuzzy: @fuzzy)

    return if @query.blank?

    @hits = Post.connection.select_all(@search_sql).to_a
  end

  def show; end
  def new;  @post = Post.new;  end
  def edit; end

  def create
    @post = Post.new(post_params)
    if @post.save
      redirect_to @post, notice: "Post created."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def update
    if @post.update(post_params)
      redirect_to @post, notice: "Post updated."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @post.destroy
    redirect_to posts_path, notice: "Post deleted.", status: :see_other
  end

  def search
    index
    render :index
  end

  private

  def set_post
    @post = Post.where("id = ?", params[:id]).first or
      raise ActiveRecord::RecordNotFound
  end

  def post_params
    params.expect(post: %i[title body topic])
  end
end
