class ApplicationController < ActionController::Base
  include Pagy::Method

  protect_from_forgery with: :exception
  allow_browser versions: :modern if respond_to?(:allow_browser)

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  # Rows of a list pane per page.
  class_attribute :list_limit, default: 50

  private

  # One page of a list pane. shared/_more ends the rows with a lazy frame, and
  # the frame asks for the next page when it scrolls into view. The collection
  # needs an order without ties, or a page can repeat a row and skip another.
  # A live list sends its row count, so its refresh holds every loaded row.
  def paginate(collection, path:)
    @list_page = turbo_frame_request_id.to_s[/\Alist-page-([1-9]\d{0,8})\z/, 1]&.to_i
    pages = @list_page ? 1 : request.headers["X-List-Rows"].to_i.ceildiv(list_limit).clamp(1, 1_000)
    pagy, rows = pagy(:offset, collection, page: @list_page || 1, limit: list_limit * pages)
    @list_total = pagy.count
    @next_page  = (@list_page || pages) + 1 if pagy.next
    @list_path  = path
    rows
  end

  # Answers the lazy frame with its rows alone. The render ends the action.
  def render_list_page
    render "shared/list_page", formats: :html, layout: false if @list_page
  end

  # Split pages: an unknown id shows a message beside the list.
  def render_missing(model, noun, back:, id: params[:id], sql: model.where(id: id.to_s).limit(1).to_sql)
    render "shared/missing", formats: :html, status: :not_found, locals: { noun: noun, back: back, id: id, sql: sql }
  end
end
