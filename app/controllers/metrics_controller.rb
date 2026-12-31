class MetricsController < ApplicationController
  layout "split"

  # The split pages show the list beside the detail pane. The live feed polls
  # every 3 s and a write redirects, so neither loads it.
  before_action :set_range, only: %i[index show]
  before_action :load_list, except: %i[live create refresh_hourly]
  before_action :set_bucket, only: %i[index show]
  before_action :set_host, only: :show

  # Host monitoring: the fleet over the picked range, downsampled.
  def index
    @rollup_sql = rollup_sql(@bucket)
    @rollup     = rows(@rollup_sql)
  end

  # One fleet host: its buckets and its newest points.
  def show
    @host_sql = rollup_sql(@bucket, hosts: [ @host ])
    @rollup   = rows(@host_sql)
    @stats    = @summary.find { |row| row["host"] == @host }
    @recent   = Metric.newest(@host)
  end

  def gauges; end

  # The hourly rollup the server keeps (a continuous aggregate), charted per
  # host beside the raw time_bucket scan the list already runs.
  def hourly
    @state      = Metric.hourly_state
    @hourly_sql = Metric.hourly_sql(since: @since)
    @hourly     = @state ? rows(@hourly_sql).reverse.group_by { |row| row["host"] } : {}
    @raw_rows   = Metric.count
  end

  def refresh_hourly
    Metric.refresh_hourly!
    redirect_to hourly_metrics_path, notice: "Refreshed #{Metric::HOURLY}."
  rescue => e
    redirect_to hourly_metrics_path, alert: "Refresh failed: #{e.message}"
  end

  def new; end

  # Realtime feed for the ApexCharts panel: every poll writes a fresh
  # sample of the sys.* gauges into the timeseries collection, then
  # reads the last 10 minutes back — a genuine NodeDB timeseries
  # write + range-read cycle per tick.
  def live
    SystemSampler.sample!
    render json: { series: SystemSampler.series }
  rescue => e
    render json: { error: e.message }, status: :service_unavailable
  end

  # The point goes to a fleet host, so the list shows it.
  def create
    host  = params[:host].to_s
    value = Float(params[:value].to_s, exception: false)
    value = 0.0 if value&.zero? # -0 reads as 0
    errors = []
    errors << "Host must be one of #{Metric::FLEET.join(', ')}." unless Metric::FLEET.include?(host)
    errors << "Value must be a number from 0 to 1. Example: 0.42." unless value&.between?(0, 1)
    return redirect_to(new_metric_path, alert: errors.join(" ")) if errors.any?

    Metric.create!(timestamp: Time.now.utc, host: host, value: value)
    redirect_to metric_path(host), notice: "Recorded #{value} on #{host}."
  rescue => e
    redirect_to new_metric_path, alert: "Insert failed: #{e.message}"
  end

  private

  # The raw rows for the default range, the hourly aggregate for a longer one.
  def raw? = @range == Metric::DEFAULT_RANGE

  def rollup_sql(bucket, **options)
    Metric.public_send(raw? ? :rollup_sql : :hourly_rollup_sql, bucket: bucket, since: @since, **options)
  end

  def rows(sql) = ActiveRecord::Base.connection.select_all(sql).to_a

  # Each host over the window, and its averages, oldest first, for the sparklines.
  def load_list
    @range     ||= Metric::DEFAULT_RANGE
    @window      = Metric::RANGES.fetch(@range)
    @since       = Time.current.beginning_of_hour - @window[:span]
    @summary_sql = raw? ? Metric.host_summary_sql(since: @since) : Metric.hourly_summary_sql(since: @since)
    @summary     = rows(@summary_sql)
    @trend_sql   = rollup_sql(@window[:trend])
    @trend       = rows(@trend_sql).reverse.group_by { |row| row["host"] }
  end

  def set_range
    @range = params[:range].presence_in(Metric::RANGES.keys)
    # Links carry a range only when it is not the default.
    @range_param = @range unless @range == Metric::DEFAULT_RANGE
  end

  def set_bucket
    @bucket = params[:bucket].presence_in(@window[:buckets]) || @window[:bucket]
  end

  # The id is a host name. Only the fleet has a pane.
  def set_host
    @host = params[:id].to_s
    render_missing Metric, "host", back: metrics_path, sql: Metric.where(host: @host).where(host: Metric::FLEET).limit(1).to_sql unless Metric::FLEET.include?(@host)
  end
end
