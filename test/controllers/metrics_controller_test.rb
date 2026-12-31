require "test_helper"

# Regression coverage for the `Metric#ts` reader: the metrics
# collection declares its TIME_KEY column as `timestamp`, so `m.ts`
# reads that attribute. Without the explicit reader on the model the
# view raised ActiveModel::MissingAttributeError on every page load.
class MetricsControllerTest < ActionDispatch::IntegrationTest
  setup { skip_if_daemon_down! }

  test "GET /metrics renders the use-case panel and the rollup tables" do
    get metrics_path, params: { bucket: "1 hour" }
    assert_response :success
    assert_select "#use-case pre code", minimum: 2
    assert_match(/time_bucket\(&#39;1 hour&#39;, timestamp\) AS bucket/, response.body)
    assert_select "#host-summary"
    assert_select "#rollup"
  end

  test "the bucket links of the use case pane keep it open" do
    get metrics_path(pane: "about")
    assert_select "#rollup a[href*='pane=about']", Metric::BUCKETS.size
  end

  test "the list shows one row per fleet host beside the use case" do
    record_fleet_points
    get metrics_path
    assert_split detail: /Use case/
    Metric::FLEET.each { |host| assert_select row(metric_path(host)), 1 }
    assert_select "#list-pane svg[role=img]", Metric::FLEET.size
    assert_select "#list-pane .query-line code", text: /GROUP BY host/
  end

  test "a host opens in the pane with its chart and newest points" do
    record_fleet_points
    get metric_path("web-01", bucket: "1 day")
    assert_response :success
    refute_match(/MissingAttributeError|missing attribute 'ts'/, response.body)
    assert_split detail: /web-01/
    assert_select "#{row(metric_path("web-01"))}[aria-current=page]", 1
    assert_select "#detail [data-open]"
    assert_select "#detail svg[role=img]", 1
    assert_select "#detail svg polygon", 1
    assert_select "#chart a[aria-current]", text: "1 day"
    assert_select "#recent tbody td code", minimum: 2
    assert_select "#detail .query-line code", text: /host IN \('web-01'\)/
  end

  test "a longer range reads the aggregate, and its links keep the range" do
    record_fleet_points
    Metric.refresh_hourly!
    Metric::RANGES.except("48h").each do |range, window|
      get metrics_path(range: range)
      assert_split detail: /Fleet, last #{window[:label]}/
      assert_select "#list-pane .query-line code", text: /FROM metrics_hourly/
      assert_select "#list-pane nav a[aria-current]", count: 1, text: window[:label]
      assert_select "#list-pane a[data-turbo-frame=detail][href=?]", metric_path("web-01", range: range), 1
      assert_select "#rollup a[href*='range=#{range}']", window[:buckets].size

      get metric_path("web-01", range: range)
      assert_select "#detail .query-line code", text: /FROM metrics_hourly/
      assert_select "#detail svg polygon", 1
      assert_select "#detail nav a[aria-current]", count: 1, text: window[:label]
    end
  end

  test "an unknown range, or a bucket too small for the range, falls back" do
    [ { range: "9y" }, { range: [ "7d" ] } ].each do |params|
      get metrics_path, params: params
      assert_response :success
      assert_select "#list-pane nav a[aria-current]", count: 1, text: "48 hours"
      assert_select "#list-pane .query-line code", text: /FROM metrics WHERE/
    end
    get metrics_path(range: "120d", bucket: "1 hour")
    assert_select "#rollup a[aria-current]", count: 1, text: "1 day"
  end

  test "the aggregate regroups to the same buckets as the raw rows" do
    conn = ActiveRecord::Base.connection
    host = "rg-#{SecureRandom.hex(4)}"
    day  = 10.days.ago.utc.beginning_of_day
    # Uneven hours: an average of the hourly averages gives another number.
    { 1.hour => 0.1, 1.hour + 60 => 0.2, 1.hour + 120 => 0.3, 5.hours => 0.9, 30.hours => 0.5 }.each do |offset, value|
      conn.execute("INSERT INTO metrics (timestamp, host, value) VALUES (#{NodeDB::SQL::Timeseries.epoch_ms(day + offset)}, #{conn.quote(host)}, #{value})")
    end
    Metric.refresh_hourly!
    numbers = lambda do |sql|
      conn.select_all(sql).map do |row|
        [ row["bucket"] && Metric.time_from(row["bucket"]), row["min_v"].to_f, row["max_v"].to_f, row["avg_v"].to_f.round(9), row["n"].to_i ]
      end
    end
    args = { since: day - 1.day, hosts: [ host ] }
    [ "6 hours", "1 day" ].each do |bucket|
      raw = numbers.(Metric.rollup_sql(bucket: bucket, **args))
      assert_equal 2, raw.size
      assert_equal raw, numbers.(Metric.hourly_rollup_sql(bucket: bucket, **args)), bucket
    end
    assert_equal numbers.(Metric.host_summary_sql(**args)), numbers.(Metric.hourly_summary_sql(**args))
  end

  test "the newest points of a quiet host come from the full scan" do
    conn = ActiveRecord::Base.connection
    host = "qt-#{SecureRandom.hex(4)}"
    conn.execute("INSERT INTO metrics (timestamp, host, value) VALUES (#{NodeDB::SQL::Timeseries.epoch_ms(9.days.ago)}, #{conn.quote(host)}, 0.4)")
    assert_equal [ 0.4 ], Metric.newest(host).map(&:value)
  end

  test "a host outside the fleet shows the missing pane" do
    [ "web-09", "web-01.json", "sys.cpu_load" ].each do |id|
      get "/metrics/#{id}"
      assert_response :not_found
      assert_split detail: /No host has this id/
      assert_select "#detail .query-line code", text: /#{Regexp.escape(id)}/
    end
  end

  test "the gauges pane holds the live charts" do
    get gauges_metrics_path
    assert_split detail: /Live system gauges/
    assert_select "#detail [data-controller=live-chart]", 1
    assert_select "#list-pane a[href='#{gauges_metrics_path}'][aria-current=page]", 1
  end

  test "the hourly pane charts the continuous aggregate beside the raw scan" do
    record_fleet_points
    Metric.refresh_hourly!
    get hourly_metrics_path
    assert_split detail: /Continuous aggregate/
    assert_select "#list-pane a[href='#{hourly_metrics_path}'][aria-current=page]", 1
    assert_select "#detail pre code", text: /CREATE CONTINUOUS AGGREGATE metrics_hourly ON metrics/
    assert_select "#aggregate-state", text: /Periodic/
    assert_select "#hourly-charts svg[role=img]", Metric::FLEET.size * 2
    assert_select "#detail form[action='#{refresh_hourly_metrics_path}'][data-turbo-frame=_top]"
    assert_select "#detail .query-line code", text: /FROM metrics_hourly/
    buckets = ActiveRecord::Base.connection.select_all(Metric.hourly_sql(since: 48.hours.ago)).map { |row| Metric.time_from(row["bucket"]) }
    assert_equal buckets.sort.reverse, buckets
  end

  test "refresh folds new rows and returns to the hourly pane" do
    conn = ActiveRecord::Base.connection
    host = "ca-#{SecureRandom.hex(4)}"
    hour = 1.hour.ago.utc.beginning_of_hour
    conn.execute("INSERT INTO metrics (timestamp, host, value) VALUES " \
                 "(#{NodeDB::SQL::Timeseries.epoch_ms(hour) + 60_000}, #{conn.quote(host)}, 0.3)")
    post refresh_hourly_metrics_path
    assert_redirected_to hourly_metrics_path
    assert_match(/metrics_hourly/, flash[:notice])
    assert_equal 1, conn.select_all(Metric.hourly_sql(since: hour - 1, hosts: [ host ])).to_a.size
  end

  test "the new point form targets the whole page" do
    get new_metric_path
    assert_split detail: /Record a point/
    assert_select "#detail form[data-turbo-frame=_top] select[name=host] option", Metric::FLEET.size
  end

  test "a recorded point opens its host pane" do
    value = format("%.6f", rand)
    assert_difference -> { Metric.where(host: "db-01").count }, 1 do
      post metrics_path, params: { host: "db-01", value: value }
    end
    assert_in_delta value.to_f, Metric.where(host: "db-01").order(timestamp: :desc).first.value.to_f, 1e-9
    assert_redirected_to metric_path("db-01")
    follow_redirect!
    assert_select "#recent tbody tr:first-child", text: /#{Regexp.escape(value.to_f.to_s)}/
  end

  test "a point outside the fleet or the 0 to 1 range is refused" do
    { { host: "web-09", value: "0.5" } => /Host must be/, { host: "web-01", value: "1.5" } => /Value must be/,
      { host: "web-01", value: "NaN" } => /Value must be/, { host: "web-01", value: "" } => /Value must be/ }.each do |params, message|
      post metrics_path, params: params
      assert_redirected_to new_metric_path
      assert_match message, flash[:alert]
    end
  end

  test "rollup returns min, avg and max per bucket and host" do
    conn = ActiveRecord::Base.connection
    # Two samples for one fleet host in the current hour.
    at = Time.current.beginning_of_hour.utc
    conn.execute(
      "INSERT INTO metrics (timestamp, host, value) VALUES " \
      "(#{(at.to_f * 1000).to_i + 1_000}, 'web-02', 0.11), (#{(at.to_f * 1000).to_i + 2_000}, 'web-02', 0.97)"
    )

    Metric::BUCKETS.each do |bucket|
      rows = conn.select_all(Metric.rollup_sql(bucket: bucket, since: at - 48.hours)).to_a
      assert rows.any?, "no rollup rows for #{bucket}"
      rows.each do |row|
        assert_includes Metric::FLEET, row["host"]
        assert_kind_of Time, Metric.time_from(row["bucket"])
        assert_operator row["min_v"].to_f, :<=, row["avg_v"].to_f
        assert_operator row["avg_v"].to_f, :<=, row["max_v"].to_f
      end
    end

    hour = conn.select_all(Metric.rollup_sql(bucket: "1 hour", since: at - 1.hour)).to_a
                .find { |row| row["host"] == "web-02" && Metric.time_from(row["bucket"]) == at }
    assert hour, "no bucket for the current hour"
    assert_in_delta 0.97, hour["max_v"].to_f, 0.001
    assert_operator hour["n"].to_i, :>=, 2

    summary = conn.select_all(Metric.host_summary_sql(since: at - 48.hours)).to_a
    assert_includes summary.map { |row| row["host"] }, "web-02"
  end

  test "Metric#ts reads the TIME_KEY timestamp attribute" do
    m = Metric.limit(1).to_a.first
    assert m, "no metrics rows: run bin/rails runner db/seeds.rb"

    assert_kind_of Time, m.ts
    assert_operator m.ts.to_i, :>, 0
  end

  test "GET /metrics/live samples the sys gauges and returns chart series" do
    get live_metrics_path
    assert_response :success

    body = JSON.parse(response.body)
    names = body["series"].map { |s| s["name"] }
    assert_equal %w[sys.cpu_load sys.disk_pct sys.mem_mb], names.sort

    # Each tick writes one point per gauge; the fresh sample must be
    # in the returned window as [epoch_ms, value] pairs.
    body["series"].each do |s|
      assert s["data"].any?, "expected points for #{s['name']}"
      ms, value = s["data"].last
      assert_kind_of Integer, ms
      assert_kind_of Numeric, value
    end
  end

  private

  # One point per fleet host a minute ago, so the 48 h window holds data however old the
  # seeds are. A point recorded now never ties with these on the second-precision timestamp.
  def record_fleet_points
    conn = ActiveRecord::Base.connection
    values = Metric::FLEET.map { |host| "(#{conn.quote(1.minute.ago.utc.iso8601)}, #{conn.quote(host)}, 0.5)" }.join(", ")
    conn.execute("INSERT INTO metrics (timestamp, host, value) VALUES #{values}")
  end
end
