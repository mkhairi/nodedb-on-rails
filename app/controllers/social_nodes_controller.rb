class SocialNodesController < ApplicationController
  layout "split", except: %i[graph recommend]

  # The split pages show the list beside the detail pane.
  before_action :load_list, except: %i[graph recommend]
  before_action :set_node, only: %i[show destroy]

  def index
    @person_a = params[:a].presence
    @person_b = params[:b].presence
    # The use case shows example ids until two people are picked.
    @path_sql   = SocialNode.path_sql(@person_a || "alice", @person_b || "lena")
    @mutual_sql = SocialNode.mutual_sql(@person_a || "alice", @person_b || "lena")
    return unless @person_a && @person_b && @person_a != @person_b

    @path   = SocialNode.shortest_path(@person_a, @person_b)
    @mutual = SocialNode.mutual_follows(@person_a, @person_b)
  end

  def show
    @depth        = (params[:depth].presence || 2).to_i.clamp(1, 6)
    @follows      = SocialNode.graph_traverse(from: @node.id, depth: 1, direction: :out)
    @followers    = SocialNode.graph_traverse(from: @node.id, depth: 1, direction: :in)
    @traverse_sql = SocialNode.traverse_sql(@node.id, depth: @depth)
    @reachable    = SocialNode.graph_traverse(from: @node.id, depth: @depth, direction: :out)
  end

  def new
    @node = SocialNode.new
  end

  def create
    @node = SocialNode.new(node_params)
    if @node.id.blank?
      @node.errors.add(:id, "is required (used as graph node identifier)")
      return render :new, status: :unprocessable_entity
    end
    if @node.save
      redirect_to social_node_path(@node), notice: "#{@node.id} added."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edge
    from, to = params[:from].to_s, params[:to].to_s
    return redirect_to(social_nodes_path, alert: "No person has the id #{from.truncate(80)}.") unless @names.key?(from)
    return redirect_to(social_node_path(from), alert: "Pick another person to follow.") if from == to || !@names.key?(to)

    SocialNode.graph_insert_edge(from: from, to: to, type: "follows")
    redirect_to social_node_path(from), notice: "#{from} follows #{to}."
  end

  def graph
    @nodes = SocialNode.all.to_a
    @pagerank = rank_map(SocialNode.graph_algo(:pagerank, damping: 0.85, iterations: 20, tolerance: 1e-4))
    respond_to do |format|
      format.html do
        # Persistent O(1) edge-store counters via SHOW GRAPH STATS.
        @stats = SocialNode.graph_stats.first
        @stats_labels = parse_label_breakdown(@stats)
      end
      format.json { render json: graph_payload(@nodes, @pagerank) }
    end
  rescue => e
    return render(json: { error: e.message }, status: :service_unavailable) if request.format.json?

    @error = e.message
    @nodes ||= []
    @pagerank = {}
    @stats = nil
    @stats_labels = []
  end

  # Personalized PageRank demo. `GRAPH ALGO PAGERANK` takes a
  # `PERSONALIZATION` clause that biases the teleport vector toward a
  # seed set. The nodedb-ruby SQL builder JSON-encodes the
  # `personalization:` Hash so the rendered DDL matches NodeDB's parser.
  #
  #   GET /social_nodes/recommend?seed=alice
  def recommend
    @seed = params[:seed].to_s.presence
    @nodes = SocialNode.all.to_a
    @ranks =
      if @seed
        rank_map(SocialNode.graph_algo(
          :pagerank,
          damping:         0.85,
          iterations:      20,
          tolerance:       1e-4,
          personalization: { @seed => 1.0 }
        ))
      else
        {}
      end
    respond_to do |format|
      format.html
      format.json { render json: { seed: @seed, ranks: @ranks } }
    end
  rescue => e
    return render(json: { error: e.message }, status: :service_unavailable) if request.format.json?

    @error = e.message
    @ranks = {}
  end

  def destroy
    @node.destroy
    redirect_to social_nodes_path, notice: "#{@node.id} deleted.", status: :see_other
  end

  private

  def load_list
    @list  = SocialNode.order(:name)
    @nodes = @list.to_a
    @names = @nodes.to_h { |node| [node.id, node.name.presence || node.id] }
  end

  def set_node
    @node = SocialNode.find_by(id: params[:id].to_s)
    render_missing "person", back: social_nodes_path, sql: SocialNode.where(id: params[:id].to_s).limit(1).to_sql unless @node
  end

  def node_params
    params.expect(social_node: %i[id name])
  end

  # GRAPH ALGO PAGERANK rows as { node id => rank }, keeping the highest
  # rank when a node repeats.
  def rank_map(rows)
    rows.each_with_object(Hash.new(0.0)) do |r, h|
      key = r["node_id"] || r["id"] || r["node"]
      val = (r["rank"] || r["score"] || r["pagerank"]).to_f
      h[key] = val if val > h[key]
    end
  end

  # Nodes and follow edges for the 3D graph. An edge can name an id with
  # no document, so those ids join the node list too.
  def graph_payload(nodes, ranks)
    names = nodes.to_h { |n| [n.id, n.name] }
    edges = SocialNode.follow_edges
    ids   = (names.keys + edges.flatten).uniq
    {
      nodes: ids.map { |id| { id: id, name: names[id] || id, rank: ranks[id] } },
      links: edges.map { |from, to| { source: from, target: to } }
    }
  end

  def parse_label_breakdown(stats_row)
    return [] unless stats_row

    raw = stats_row["labels"].to_s
    return [] if raw.empty?

    JSON.parse(raw)
  rescue JSON::ParserError
    []
  end
end
