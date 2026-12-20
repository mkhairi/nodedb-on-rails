# Row-level security demo. One shared collection (rls_notes) carries a
# policy `owner = $auth.username`. A user switcher in the toolbar flips
# the connection between two demo users; the same list then shows only
# that user's rows, with no WHERE clause in the app. The "App" view uses
# the app's own superuser connection, which bypasses the policy and sees
# every row — the contrast that makes the filtering legible.
#
# The demo only reads (filtered) and inserts a note owned by the current
# user; a write claiming another owner is refused by the server. No UI
# edits or reassigns ownership. See RlsSession.
class RlsController < ApplicationController
  layout "split"

  before_action :ensure_demo
  before_action :set_view
  before_action :load_notes, only: %i[index show]

  def index; end

  def show
    @note = @app_view ? RlsNote.find_by(id: params[:id])&.attributes : @user&.session&.find_note(params[:id])
    render_missing(RlsNote, "note", back: rls_path(as: @as)) unless @note
  end

  def create_note
    return redirect_to rls_path, alert: "No demo user available." unless @user

    @user.session.add_note!(params[:body].presence || "note from #{@user.label}")
    redirect_to rls_path(as: @user.username), notice: "Note added as #{@user.label}."
  rescue PG::InsufficientPrivilege => e
    redirect_to rls_path(as: @user.username), alert: "Refused: #{e.message.lines.first.strip}"
  end

  private

  # Provision the two demo users and seed their notes on first visit.
  # Idempotent. Falls back to whatever is already provisioned if the
  # daemon is unavailable.
  def ensure_demo
    @users = RlsUser.ensure_demo!
  rescue StandardError
    @users = RlsUser.demo
  end

  # "app" is the superuser view; otherwise the named demo user, or the
  # default when the name is unknown.
  def set_view
    @as       = params[:as].to_s
    @app_view = @as == "app"
    @user     = @app_view ? nil : (@users.find { |u| u.username == @as } || @users.first)
    @as       = @user&.username unless @app_view
  end

  def load_notes
    @total = RlsNote.count
    @notes = if @app_view
      RlsNote.newest_first.map { |note| note.attributes.slice("id", "owner", "body", "created_at") }
    else
      @user&.session&.notes&.reverse || []
    end
  end
end
