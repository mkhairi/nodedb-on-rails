class SocialNodesController < ApplicationController
  layout "split"

  # Every page shows the list beside the detail pane. graph and recommend load
  # it inside the action, so their rescue reports a list that did not load.
  before_action :load_list, except: %i[graph recommend]
  before_action :set_node, only: %i[show destroy]

  def index
    @person_a = params[:a].to_s.presence
    @person_b = params[:b].to_s.presence
    # The use case shows example ids until two people are picked.
    @path_sql   = SocialNode.path_sql(@person_a || "alice", @person_b || "lena")
    @mutual_sql = SocialNode.mutual_sql(@person_a || "alice", @person_b || "lena")
    return unless @person_a && @person_b && @person_a != @person_b

    @path   = SocialNode.shortest_path(@person_a, @person_b)
    @mutual = SocialNode.mutual_follows(@person_a, @person_b)
  end

  def show
    @depth        = (params[:depth].to_s.presence || 2).to_i.clamp(1, 6)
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
    # Node colour: the PageRank band, or the Louvain community.
    @color = params[:color] == "community" ? "community" : "rank"
    load_list
    @ranks = rank_map(SocialNode.pagerank)
    respond_to do |format|
      format.html do
        # With two people, the view lights the shortest path between them.
        a, b = params[:a].to_s.presence, params[:b].to_s.presence
        @pair = [ a, b ] if a && b && a != b
        @path = SocialNode.shortest_path(*@pair) if @pair
        # Persistent O(1) edge-store counters via SHOW GRAPH STATS.
        @stats = SocialNode.graph_stats.first
        @stats_labels = parse_label_breakdown(@stats)
        @components = SocialNode.component_count(@nodes.map(&:id))
        @communities = SocialNode.communities if @color == "community"
      end
      format.json { render json: graph_payload(@nodes, @ranks) }
    end
  rescue => e
    return render(json: { error: e.message }, status: :service_unavailable) if request.format.json?

    @error = e.message
    @pair = nil # a failed GRAPH PATH is no answer about the path
    @nodes ||= []
    @ranks = {}
    @stats = nil
    @stats_labels = []
    @communities = nil
  end

  # Personalized PageRank demo. `GRAPH ALGO PAGERANK` takes a
  # `PERSONALIZATION` clause that biases the teleport vector toward a
  # seed set. The nodedb-ruby SQL builder JSON-encodes the
  # `personalization:` Hash so the rendered DDL matches NodeDB's parser.
  #
  #   GET /social_nodes/recommend?seed=alice
  def recommend
    @seed = params[:seed].to_s.presence
    load_list
    @ranks = @seed ? rank_map(SocialNode.pagerank(seed: @seed)) : {}
    respond_to do |format|
      format.html
      format.json { render json: { seed: @seed, ranks: @ranks } }
    end
  rescue => e
    return render(json: { error: e.message }, status: :service_unavailable) if request.format.json?

    @error = e.message
    @nodes ||= []
    @ranks = {}
  end

  def destroy
    @node.destroy
    redirect_to social_nodes_path, notice: "#{@node.id} deleted.", status: :see_other
  end

  private

  def load_list
    # The pickers, the names and the graph need every person. Only the list has pages.
    @list   = SocialNode.order(:name, :id)
    @nodes  = @list.to_a
    @names  = @nodes.to_h { |node| [ node.id, node.name.presence || node.id ] }
    @people = paginate(@nodes, path: social_nodes_path)
    render_list_page
  end

  def set_node
    @node = SocialNode.find_by(id: params[:id].to_s)
    render_missing SocialNode, "person", back: social_nodes_path unless @node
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
    names = nodes.to_h { |n| [ n.id, n.name ] }
    edges = SocialNode.follow_edges
    ids   = (names.keys + edges.flatten).uniq
    # The community's place in SocialNode.communities, nil without follows.
    # Rank mode skips Louvain.
    groups = @color == "community" ? SocialNode.communities[:groups] : []
    slots = groups.each_with_index.flat_map { |group, i| group.map { |id| [ id, i ] } }.to_h
    {
      nodes: ids.map { |id| { id: id, name: names[id] || id, rank: ranks[id], community: slots[id] } },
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
