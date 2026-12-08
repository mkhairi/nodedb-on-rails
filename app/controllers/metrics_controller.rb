class MetricsController < ApplicationController
  def index
    @metrics = Metric.all.to_a.sort_by { |m| m.ts.to_s }.reverse.first(50)
    @buckets = bucketed_averages
    load_use_case
  rescue => e
    @error   = e.message
    @metrics ||= []
    @buckets ||= []
    @rollup  ||= []
    @summary ||= []
  end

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

  def create
    # Raw INSERT: AR's wrapped insert into a timeseries collection trips
    # NodeDB's MVCC ("could not serialize access due to concurrent
    # update"); a direct statement is the pattern used by db/seeds.rb.
    conn = ActiveRecord::Base.connection
    conn.execute(
      "INSERT INTO metrics (timestamp, host, value) VALUES (" \
      "#{conn.quote(Time.now.utc.iso8601)}, " \
      "#{conn.quote(params[:host].presence || 'web-01')}, " \
      "#{params[:value].to_f})"
    )
    redirect_to metrics_path, notice: "Metric recorded."
  rescue => e
    redirect_to metrics_path, alert: "Insert failed: #{e.message}"
  end

  private

  # Host monitoring: the last 48 hours of the fleet, downsampled.
  def load_use_case
    @bucket = Metric::BUCKETS.include?(params[:bucket]) ? params[:bucket] : "6 hours"
    since   = Time.current.beginning_of_hour - 48.hours
    conn    = ActiveRecord::Base.connection

    @rollup_sql  = Metric.rollup_sql(bucket: @bucket, since: since)
    @summary_sql = Metric.host_summary_sql(since: since)
    @rollup  = conn.select_all(@rollup_sql).to_a
    @summary = conn.select_all(@summary_sql).to_a
  end

  # AVG()/GROUP over a time_bucket — works on both transports since
  # NodeDB's response-shaping rework. Fails soft to an empty table on
  # a stricter build rather than raising.
  def bucketed_averages
    sql = "SELECT #{Metric.time_bucket('1 minute', as: :bucket)}, " \
          "host, AVG(value) AS avg_value " \
          "FROM metrics GROUP BY bucket, host"
    # NodeDB drops the AS alias on aggregate columns (returns "avg(value)");
    # normalize so the view can rely on "avg_value".
    ActiveRecord::Base.connection.execute(sql).to_a.map do |row|
      row["avg_value"] ||= row["avg(value)"]
      row
    end
  rescue StandardError
    []
  end
end
