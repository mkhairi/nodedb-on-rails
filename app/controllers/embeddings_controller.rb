class EmbeddingsController < ApplicationController
  EXAMPLE = [ 0.9, 0.1, 0.1 ].freeze
  VECTOR_HINT = "A vector needs 3 comma-separated numbers, e.g. 0.2, 0.9, 0.2".freeze

  layout "split"

  # The split pages show the list beside the detail pane.
  before_action :load_list, unless: -> { request.format.json? && action_name.in?(%w[index search]) }

  def index
    respond_to do |format|
      format.html { load_use_case }
      format.json { render json: { points: Embedding.points } }
    end
  rescue => e
    raise unless request.format.json?

    render json: { error: e.message }, status: :service_unavailable
  end

  # The article is its own nearest neighbour, so this lists five others.
  def show
    @point = @points.find { |point| point[:id] == params[:id] }
    return render_missing(Embedding, "article", back: embeddings_path) unless @point
    return unless @point[:vec].size == 3 # the view says so

    @nearest_sql = Embedding.nearest_sql(@point[:vec], limit: 6)
    @nearest     = neighbours(@nearest_sql)
  end

  def new; end

  def search
    @vector  = parse_vec(params[:q])
    @results = @vector ? neighbours(Embedding.nearest_sql(@vector)) : []
    respond_to do |format|
      format.html do
        @error = VECTOR_HINT if @vector.nil? && params[:q].present?
        load_use_case
        render :index
      end
      format.json { render json: { vector: @vector, results: @results } }
    end
  rescue ActionController::UnknownFormat
    raise
  rescue => e
    return render(json: { error: e.message }, status: :service_unavailable) if request.format.json?

    @error   = e.message
    @results = []
    @topic_counts ||= {}
    @by_topic_sql ||= Embedding.by_topic_sql(Embedding::TOPICS.first)
    @by_topic     ||= []
    render :index
  end

  # One fused query, plus the two single-signal rankings it combines. The
  # defaults give a result on the first GET. A topic outside
  # Embedding::TOPICS is ignored.
  def hybrid
    @text   = params[:q].to_s.presence || "logging recovery"
    @vector = parse_vec(params[:vec].presence || "0.2, 0.9, 0.2")
    @topic  = params[:topic] if Embedding::TOPICS.include?(params[:topic])
    return @error = VECTOR_HINT unless @vector

    scope        = @topic ? Embedding.where(topic: @topic) : Embedding
    @fused       = scope.hybrid_search(@text, embedding: @vector, limit: Embedding::HYBRID_LIMIT).load
    @fused_sql   = @fused.to_sql
    by_text      = Embedding.select(:id, :title).fts_search(@text, limit: Embedding::HYBRID_LIMIT)
    by_vector    = Embedding.select(:id, :title).nearest_vector(@vector, limit: Embedding::HYBRID_LIMIT)
    @text_sql    = by_text.to_sql
    @vector_sql  = by_vector.to_sql
    @text_hits   = by_text.load
    @vector_hits = by_vector.load
  rescue => e
    @error = e.message
  end

  # One GRAPH RAG FUSION statement fuses the vector seeds, the walk along
  # their citation edges, and BM25 on the title. The defaults give a result
  # on the first GET. An empty text leaves the BM25 leg out. A depth outside
  # 0..2 falls back to 1.
  def graphrag
    @text   = params[:q].nil? ? "retrieval" : params[:q].to_s
    @vector = parse_vec(params[:vec].presence || "0.9, 0.1, 0.1")
    depth   = Integer(params[:depth].to_s, exception: false)
    @depth  = GraphRag::DEPTHS.include?(depth) ? depth : 1
    return @error = VECTOR_HINT unless @vector

    @fusion_sql = GraphRag.fusion_sql(depth: @depth, text: @text)
    @hits       = GraphRag.search(vector: @vector, depth: @depth, text: @text)
  rescue => e
    @error = e.message
  end

  def create
    vec = parse_vec(params[:embedding])
    @error = VECTOR_HINT unless vec
    return render(:new, status: :unprocessable_entity) if @error

    id = "user_#{SecureRandom.hex(4)}"
    Embedding.create!(
      id:        id,
      title:     params[:title].presence || "untitled",
      topic:     params[:topic].presence,
      embedding: vec
    )
    redirect_to embedding_path(id), notice: "Article added."
  rescue => e
    @error = "Insert failed: #{e.message}"
    render :new, status: :unprocessable_entity
  end

  private

  def load_list
    @points = Embedding.points
    @list   = paginate(@points, path: embeddings_path)
    render_list_page
  end

  # The schemaless collection does not declare the topic field. The panel
  # shows the example SQL until a topic is picked.
  def load_use_case
    @topic        = params[:topic].to_s.presence
    @topic_counts = Embedding.topic_counts
    @by_topic_sql = Embedding.by_topic_sql(@topic || Embedding::TOPICS.first)
    @by_topic     = @topic ? Embedding.connection.select_all(@by_topic_sql).to_a : []
  end

  # SEARCH returns the document fields with the surrogate and the
  # distance, so the title comes from the row itself.
  def neighbours(sql)
    Embedding.connection.select_all(sql).map do |row|
      { "id" => row["id"], "surrogate" => row["_surrogate"], "title" => row["title"], "distance" => row["distance"]&.to_f }
    end
  end

  def parse_vec(raw)
    parts = raw.to_s.split(",").map(&:strip)
    return nil unless parts.size == 3 && parts.all? { |p| p.match?(/\A-?\d+(\.\d+)?\z/) }

    vector = parts.map(&:to_f)
    vector if vector.all?(&:finite?) # hundreds of digits make an Infinity
  end
end
