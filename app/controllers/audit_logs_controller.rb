# NodeDB BITEMPORAL collection demo. The list is the log as it stands now, or
# as it stood at a commit (`as_of`, in ms). An entry shows all its versions.
# Reads and writes are plain ActiveRecord. The versions come from the
# NodeDB::Bitemporal concern.
class AuditLogsController < ApplicationController
  layout "split"

  # Every page shows the list beside the detail pane.
  before_action :load_list

  # The example is the oldest entry of the list that has a correction.
  def index
    corrected = @logs.reverse.find { |log| @versions[log.id].to_a.size > 1 }
    @example  = @versions[corrected.id].min_by { |v| v["_ts_system"].to_i } if corrected
  end

  # A deleted entry keeps its versions, so the trail decides what exists.
  def show
    @trail = AuditLog.trail(params[:id].to_s)
    return render_missing(AuditLog, "entry", back: audit_logs_path(@filter)) if @trail.empty?

    @shown   = @as_of ? @trail.rindex { |v| v["_ts_system"].to_i <= @as_of } : @trail.size - 1
    @version = @trail[@shown || 0]
    @deleted = !AuditLog.exists?(id: params[:id].to_s)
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
    @list_sql = @as_of ? "#{AuditLog.as_of_sql(@as_of)} ORDER BY recorded_at DESC" : AuditLog.order(recorded_at: :desc).to_sql
    @logs     = AuditLog.find_by_sql(@list_sql)
    @versions = AuditLog.versions.group_by { |v| v["id"] }
  end

  def log_params
    params.expect(audit_log: %i[actor action target context])
  end
end
