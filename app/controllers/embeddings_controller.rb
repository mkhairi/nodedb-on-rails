class EmbeddingsController < ApplicationController
  def index
    respond_to do |format|
      format.html do
        @catalog = Embedding::SAMPLES
        @results = []
        load_use_case
      end
      format.json { render json: { points: Embedding.points } }
    end
  rescue => e
    raise unless request.format.json?

    render json: { error: e.message }, status: :service_unavailable
  end

  def search
    @catalog = Embedding::SAMPLES
    @vector  = parse_vec(params[:q])
    @results = @vector ? neighbours(@vector) : []
    respond_to do |format|
      format.html do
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
    @catalog = Embedding::SAMPLES
    @results = []
    @topic_counts ||= {}
    @by_topic     ||= []
    render :index
  end

  # One fused query, plus the two single-signal rankings it combines. The
  # defaults give a result on the first GET. A topic outside
  # Embedding::TOPICS is ignored.
  def hybrid
    @text   = params[:q].presence || "logging recovery"
    @vector = parse_vec(params[:vec].presence || "0.2, 0.9, 0.2")
    @topic  = params[:topic] if Embedding::TOPICS.include?(params[:topic])
    @fused, @text_hits, @vector_hits = [], [], []
    unless @vector
      @error = "Vector needs 3 comma-separated numbers, e.g. 0.2, 0.9, 0.2"
      return
    end

    @fused_sql   = Embedding.hybrid_sql(vector: @vector, text: @text, topic: @topic)
    @text_sql    = Embedding.text_sql(text: @text)
    @vector_sql  = Embedding.vector_sql(vector: @vector)
    @fused       = Embedding.hybrid(vector: @vector, text: @text, topic: @topic)
    @text_hits   = Embedding.text_ranking(text: @text)
    @vector_hits = Embedding.vector_ranking(vector: @vector)
  rescue => e
    @error = e.message
    @fused, @text_hits, @vector_hits = [], [], []
  end

  def create
    vec = parse_vec(params[:embedding])
    unless vec
      return redirect_to(embeddings_path, alert: "Embedding needs 3 comma-separated numbers, e.g. 0.1, 0.2, 0.3")
    end

    Embedding.insert_vector(
      id:    "user_#{SecureRandom.hex(4)}",
      title: params[:title].presence || "untitled",
      topic: params[:topic].presence,
      vec:   vec
    )
    redirect_to embeddings_path, notice: "Embedding added (searchable; not in the seed catalog)."
  rescue => e
    redirect_to embeddings_path, alert: "Insert failed: #{e.message}"
  end

  private

  # Topic is an undeclared field of the schemaless documents. The panel
  # shows the example SQL until a topic is picked.
  def load_use_case
    @topic        = params[:topic].presence
    @topic_counts = Embedding.topic_counts
    @by_topic_sql = Embedding.by_topic_sql(@topic || Embedding::TOPICS.first)
    @by_topic     = @topic ? Embedding.connection.select_all(@by_topic_sql).to_a : []
  end

  # SEARCH returns the document fields with the surrogate and the
  # distance, so the title comes from the row itself.
  def neighbours(vector)
    sql = NodeDB::SQL::Vector.search(table: Embedding.table_name, column: "embedding", embedding: vector, limit: 5)
    Embedding.connection.select_all(sql).map do |row|
      { "id" => row["id"], "surrogate" => row["_surrogate"], "title" => row["title"], "distance" => row["distance"]&.to_f }
    end
  end

  def parse_vec(raw)
    parts = raw.to_s.split(",").map(&:strip)
    return nil unless parts.size == 3 && parts.all? { |p| p.match?(/\A-?\d+(\.\d+)?\z/) }

    parts.map(&:to_f)
  end
end
