class ApplicationController < ActionController::Base
  protect_from_forgery with: :null_session
  allow_browser versions: :modern if respond_to?(:allow_browser)

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  private

  # Split pages: an unknown id shows a message beside the list.
  def render_missing(model, noun, back:, id: params[:id], sql: model.where(id: id.to_s).limit(1).to_sql)
    render "shared/missing", formats: :html, status: :not_found, locals: { noun: noun, back: back, id: id, sql: sql }
  end
end
