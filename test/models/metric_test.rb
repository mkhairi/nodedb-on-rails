require "test_helper"

# The continuous aggregate metrics_hourly folds new metrics rows into hourly
# buckets. After a refresh, its row for a host and hour must equal what a raw
# time_bucket scan computes. The host is unique to the run, so other writes to
# the shared database never land in the asserted bucket.
class MetricTest < ActiveSupport::TestCase
  setup { skip_if_daemon_down! }

  test "a refreshed hourly bucket equals the raw time_bucket scan" do
    conn = ActiveRecord::Base.connection
    host = "ca-#{SecureRandom.hex(4)}"
    hour = 1.hour.ago.utc.beginning_of_hour
    ms   = NodeDB::SQL::Timeseries.epoch_ms(hour)
    conn.execute("INSERT INTO metrics (timestamp, host, value) VALUES " \
                 "(#{ms + 60_000}, #{conn.quote(host)}, 0.2), (#{ms + 120_000}, #{conn.quote(host)}, 0.6)")

    Metric.refresh_hourly!

    folded  = conn.select_all(Metric.hourly_sql(since: hour - 1, hosts: [ host ])).to_a
    scanned = conn.select_all(Metric.rollup_sql(bucket: "1 hour", since: hour, hosts: [ host ])).to_a
    assert_equal 1, folded.size, "expected one folded bucket, got #{folded.inspect}"
    assert_equal hour, Metric.time_from(folded.first["bucket"])
    assert_equal 2, folded.first["n"].to_i
    %w[min_v avg_v max_v].each do |key|
      assert_in_delta scanned.first[key].to_f, folded.first[key].to_f, 1e-9, key
    end
  end

  test "SystemSampler.sample! stores one row per gauge" do
    assert_difference -> { Metric.where(host: SystemSampler::SERIES.keys).count }, 3 do
      SystemSampler.sample!
    end
  end

  test "the server lists metrics_hourly with a periodic refresh" do
    state = Metric.hourly_state
    assert state, "SHOW CONTINUOUS AGGREGATES has no metrics_hourly"
    assert_equal "metrics", state["source"]
    assert_match(/Periodic/, state["refresh_policy"])
  end
end
