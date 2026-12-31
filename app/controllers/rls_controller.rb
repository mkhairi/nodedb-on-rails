# Row-level security demo. One shared collection (rls_notes) carries a
# policy `owner = $auth.username`. A user switcher in the toolbar flips
# the connection between two demo users; the same list then shows only
# that user's rows, with no WHERE clause in the app. The "App" view uses
# the app's own superuser connection, which bypasses the policy and sees
# every row — the contrast that makes the filtering legible.
#
# The demo only reads (filtered) and inserts a note owned by the current
# user; an INSERT claiming another owner is refused by the server. No UI
# edits or reassigns ownership. See RlsSession.
class RlsController < ApplicationController
  layout "split"

  before_action :ensure_demo
  before_action :set_view
  before_action :load_notes, only: %i[index show]

  # Without a connection as the demo user there are no rows to show.
  rescue_from PG::ConnectionBad, PG::UnableToSend, with: :session_error

  def index
    @total = RlsNote.count
  end

  def show
    @note = @app_view ? RlsNote.find_by(id: params[:id])&.attributes : @user&.session&.find_note(params[:id])
    return if @note

    sql = @app_view ? nil : "#{RlsSession::NOTES_SQL} WHERE id = $1"
    render_missing(RlsNote, "note", back: rls_path(as: @as), **({ sql: sql }.compact))
  end

  def create_note
    return redirect_to rls_path, alert: "No demo user available." unless @user

    @user.session.add_note!(params[:body].presence || "note from #{@user.label}")
    redirect_to rls_path(as: @user.username), notice: "Note added as #{@user.label}."
  rescue PG::InsufficientPrivilege => e
    redirect_to rls_path(as: @user.username), alert: "Refused: #{e.message.lines.first.strip}"
  end

  private

  def session_error(error)
    @session_error = error.message.strip
    @notes = []
    render :session_error, status: :service_unavailable
  end

  # Provision the two demo users, heal the policy, and seed their notes on
  # first visit. Idempotent. A failure (daemon down) leaves @users empty,
  # and set_view then degrades to the app view.
  def ensure_demo
    @users = RlsUser.ensure_demo!
  rescue StandardError => e
    Rails.logger.warn("RlsController#ensure_demo: #{e.class}: #{e.message.strip}")
    @users = []
  end

  # "app" is the superuser view; otherwise the named demo user, or the
  # default when the name is unknown. With no demo users, the page shows
  # the app view rather than a blank user.
  def set_view
    @as       = params[:as].to_s
    @app_view = @as == "app" || @users.empty?
    @user     = @app_view ? nil : (@users.find { |u| u.username == @as } || @users.first)
    @as       = @app_view ? "app" : @user.username
    @filter   = { as: @as }
  end

  def load_notes
    notes = if @app_view
      RlsNote.newest_first.map { |note| note.attributes.slice("id", "owner", "body", "created_at") }
    else
      @user.session.notes.reverse
    end
    @notes = paginate(notes, path: rls_path(@filter))
    render_list_page
  end
end
