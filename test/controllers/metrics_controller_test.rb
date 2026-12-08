require "test_helper"

# Regression coverage for the `Metric#ts` reader: the metrics
# collection declares its TIME_KEY column as `timestamp`, so `m.ts`
# reads that attribute. Without the explicit reader on the model the
# view raised ActiveModel::MissingAttributeError on every page load.
class MetricsControllerTest < ActionDispatch::IntegrationTest
  setup { skip_if_daemon_down! }

  test "GET /metrics returns 200 without MissingAttributeError" do
    get metrics_path
    assert_response :success
    refute_match(/MissingAttributeError|missing attribute 'ts'/, response.body)
  end

  test "GET /metrics renders the use-case panel and the rollup tables" do
    get metrics_path, params: { bucket: "1 hour" }
    assert_response :success
    assert_select "#use-case pre code", minimum: 2
    assert_match(/time_bucket\(&#39;1 hour&#39;, timestamp\) AS bucket/, response.body)
    assert_select "#host-summary"
    assert_select "#rollup"
    refute_select ".alert h2", text: /ERROR|error/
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
    skip "no metrics seeded yet" if m.nil?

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
end
