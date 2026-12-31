# NodeDB BITEMPORAL collection demo. The list is the log as it stands now, or
# as it stood at a commit (`as_of`, in ms). An entry shows all its versions.
# Reads and writes are plain ActiveRecord. The versions come from the
# NodeDB::Bitemporal concern.
class AuditLogsController < ApplicationController
  layout "split"

  # Every page shows the list beside the detail pane.
  before_action :load_list

  # The example is the oldest entry of the list that has a correction. The
  # timeline draws the entries of the first page with their deletes.
  def index
    @entries  = AuditLog.versions.group_by { |v| v["id"] }
    corrected = @list.where(id: @entries.filter_map { |id, versions| id if versions.size > 1 }).to_a.last
    @example  = @entries[corrected.id].min_by { |v| v["_ts_system"].to_i } if corrected
    @lanes    = @logs.reverse.map { |log| [ log, @history[log.id].to_a ] }
  end

  # A deleted entry keeps its versions, so the trail decides what exists.
  def show
    id = params[:id].to_s
    @trail = AuditLog.trail(id)
    return render_missing(AuditLog, "entry", back: audit_logs_path(@filter), sql: AuditLog.history_sql(id)) if @trail.empty?

    @shown   = @as_of ? @trail.rindex { |v| v["_ts_system"].to_i <= @as_of } : @trail.size - 1
    @version = @trail[@shown || 0]
    # Recorded by then, and not in the list of that time.
    @deleted = @shown && @list.where(id: id).to_a.empty?
    # The statement also returns a row per delete, which the trail leaves out.
    @rows    = AuditLog.history(id, include_tombstones: true).size
  end

  def new
    @log = AuditLog.new
  end

  def create
    @log = AuditLog.new(log_params.merge(recorded_at: Time.current.iso8601))
    @log.context = "{}" if @log.context.blank?
    if @log.save
      redirect_to audit_log_path(@log), notice: "Entry recorded."
    else
      render :new, status: :unprocessable_entity
    end
  end

  private

  def load_list
    @as_of    = params[:as_of].to_s[/\A\d{1,13}\z/]&.to_i
    @filter   = { as_of: @as_of }.compact
    @list     = (@as_of ? AuditLog.as_of(@as_of) : AuditLog.all).order(recorded_at: :desc, id: :asc)
    @logs     = paginate(@list, path: audit_logs_path(@filter))
    history   = AuditLog.where(id: @logs.map(&:id)).versions(include_tombstones: true)
    @history  = history.group_by { |v| v["id"] }
    @versions = NodeDB::Bitemporal.version_rows(history, include_tombstones: false).group_by { |v| v["id"] }
    render_list_page
  end

  def log_params
    params.expect(audit_log: %i[actor action target context])
  end
end
