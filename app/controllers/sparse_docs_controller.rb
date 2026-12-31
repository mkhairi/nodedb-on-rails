class SparseDocsController < ApplicationController
  DEFAULT_QUERY = "replication backup latency".freeze

  layout "split"

  # The split pages show the list beside the detail pane.
  before_action :load_list
  before_action :set_doc, only: %i[show destroy]

  # A first visit runs DEFAULT_QUERY. A blank query, or one with no
  # vocabulary word, runs no search and shows a hint. Unknown words are
  # listed as ignored.
  def index
    @query   = (params.key?(:q) ? params[:q].to_s : DEFAULT_QUERY).strip[0, SparseDoc::QUERY_MAX]
    parsed   = SparseDoc.parse_query(@query)
    @ignored = parsed[:ignored]
    @hits    = []
    return if parsed[:weights].empty?

    @query_terms = SparseDoc.term_labels(parsed[:weights])
    @literal     = SparseDoc.type_for_attribute(:terms).serialize(parsed[:weights])
    search       = SparseDoc.nearest_sparse(:terms, parsed[:weights], limit: SparseDoc::SEARCH_LIMIT)
    @search_sql  = search.to_sql
    @hits        = search.sort_by { |doc| [ -doc.search_score, doc.id ] } # ties by id
  rescue => e
    @error = e.message
  end

  def show; end

  def new
    @doc = SparseDoc.new
  end

  # The model computes `terms` from the title and the body.
  def create
    @doc = SparseDoc.new(id: "doc_#{SecureRandom.hex(4)}", **doc_params)
    if @doc.save
      redirect_to sparse_doc_path(@doc), notice: "Doc added."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def destroy
    @doc.destroy
    redirect_to sparse_docs_path, notice: "#{@doc.title} deleted.", status: :see_other
  end

  private

  def load_list
    @docs = paginate(SparseDoc.order(:id), path: sparse_docs_path)
    render_list_page
  end

  def set_doc
    @doc = SparseDoc.find_by(id: params[:id].to_s)
    render_missing SparseDoc, "doc", back: sparse_docs_path unless @doc
  end

  def doc_params
    params.expect(sparse_doc: %i[title body]).to_h.symbolize_keys
  end
end
