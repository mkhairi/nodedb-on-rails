class ApplicationController < ActionController::Base
  protect_from_forgery with: :null_session
  allow_browser versions: :modern if respond_to?(:allow_browser)

  private

  # Split pages: an unknown id shows a message beside the list.
  def render_missing(noun, back:, sql:)
    render "shared/missing", status: :not_found, locals: { noun: noun, back: back, sql: sql }
  end
end
