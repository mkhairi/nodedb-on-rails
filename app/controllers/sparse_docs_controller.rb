class SparseDocsController < ApplicationController
  DEFAULT_QUERY = "replication backup latency".freeze

  # A first visit runs DEFAULT_QUERY. A blank query, or one with no
  # vocabulary word, runs no search and shows a hint. Unknown words are
  # listed as ignored.
  def index
    @query   = (params.key?(:q) ? params[:q].to_s : DEFAULT_QUERY).strip[0, SparseDoc::QUERY_MAX]
    parsed   = SparseDoc.parse_query(@query)
    @ignored = parsed[:ignored]
    @hits    = []
    if parsed[:weights].any?
      @query_terms = SparseDoc.term_labels(parsed[:weights])
      @literal     = SparseDoc.literal(parsed[:weights])
      @search_sql  = SparseDoc.search_sql(parsed[:weights])
      @hits        = SparseDoc.search(parsed[:weights])
    end
    @docs = SparseDoc.listing
  rescue => e
    @error = e.message
    @hits ||= []
    @docs ||= []
  end

  # The model computes `terms` from the title and the body.
  def create
    title = params[:title].to_s.strip
    body  = params[:body].to_s.strip

    errors = []
    errors << "Title is required. Example: Rust client quickstart." if title.empty?
    errors << "Title must be at most #{SparseDoc::TITLE_MAX} characters (got #{title.length})." if title.length > SparseDoc::TITLE_MAX
    errors << "Body must be at most #{SparseDoc::BODY_MAX} characters (got #{body.length})." if body.length > SparseDoc::BODY_MAX
    return redirect_to(sparse_docs_path, alert: errors.join(" ")) if errors.any?

    doc = SparseDoc.create!(id: "doc_#{SecureRandom.hex(4)}", title: title, body: body)
    redirect_to sparse_docs_path, notice: "Added #{doc.id} with terms #{doc.terms}."
  rescue => e
    redirect_to sparse_docs_path, alert: "Add failed: #{e.message}"
  end

  def destroy
    removed = SparseDoc.where(id: params[:id].to_s).delete_all
    if removed.zero?
      redirect_to sparse_docs_path, alert: "No doc with id #{params[:id]}. It is gone already.", status: :see_other
    else
      redirect_to sparse_docs_path, notice: "Deleted #{params[:id]}.", status: :see_other
    end
  rescue => e
    redirect_to sparse_docs_path, alert: "Delete failed: #{e.message}", status: :see_other
  end
end
