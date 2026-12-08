# NodeDB BITEMPORAL collection demo. Reads and writes are plain
# ActiveRecord on current upstream; time-travel reads come from the
# NodeDB::Bitemporal concern (versions / history / as_of).
class AuditLogsController < ApplicationController
  def index
    @logs     = AuditLog.all.sort_by { |l| l.recorded_at.to_s }.reverse
    @versions = AuditLog.versions.reverse
    load_use_case
  end

  def create
    AuditLog.record!(
      actor:       params[:actor].presence       || "anonymous",
      action:      params[:action_name].presence || "viewed",
      target:      params[:target].presence      || "/articles",
      context:     params[:context].presence     || "{}",
      recorded_at: Time.current.iso8601
    )
    redirect_to audit_logs_path, notice: "Audit entry recorded."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to audit_logs_path, alert: "Failed: #{e.record.errors.full_messages.to_sentence}"
  end

  private

  # Compliance view: entries that were corrected after the fact, the
  # trail of one of them, and the whole log as it stood at a commit.
  def load_use_case
    # Oldest first, and capped: test and smoke runs add corrected entries.
    @corrected  = @versions.reverse.group_by { |v| v["id"] }
                           .select { |_, versions| versions.size > 1 }.first(8).to_h
    @history_id = params[:history].presence || @corrected.keys.first
    @trail      = @history_id ? AuditLog.trail(@history_id) : []
    # The panel shows a placeholder id until an entry has a trail.
    @history_sql = AuditLog.history_sql(@history_id || "<entry id>")

    # Default: the commit of the first version, so the log reads as it
    # did before the correction.
    @as_of_ms   = params[:as_of].to_s.match?(/\A\d+\z/) ? params[:as_of].to_i : @trail.first&.fetch("_ts_system")&.to_i
    @as_of_sql  = AuditLog.as_of_sql(@as_of_ms || (Time.current.to_f * 1000).to_i)
    @as_of_rows = @as_of_ms ? AuditLog.rows_as_of(@as_of_ms) : []
  end
end
