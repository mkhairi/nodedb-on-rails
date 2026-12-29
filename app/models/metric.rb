class Metric < ApplicationRecord
  include NodeDB::Timeseries

  self.primary_key = nil

  # The collection declares its TIME_KEY column as `timestamp`, the name
  # `NodeDB::SQL::Timeseries` filters on. `ts` is the user-facing accessor
  # and always returns a Time.
  def ts
    self.class.time_from(self[:timestamp])
  end

  # A timestamp column or a time_bucket() value as a Time, on either
  # transport. A raw row carries it as ISO 8601 text.
  def self.time_from(value)
    case value
    when String then Time.zone.parse(value).utc
    else value
    end
  end

  # The hosts db/seeds.rb writes telemetry for.
  FLEET   = %w[web-01 web-02 db-01].freeze
  BUCKETS = [ "1 hour", "6 hours", "1 day" ].freeze
  STEPS   = BUCKETS.zip([ 1.hour, 6.hours, 1.day ]).to_h.freeze

  def self.fleet_filter(since, hosts: FLEET)
    hosts = hosts.map { |host| connection.quote(host) }.join(", ")
    "host IN (#{hosts}) AND #{NodeDB::SQL::Timeseries.since_clause(since)}"
  end

  # Downsampled view: one row per bucket and host, newest bucket first.
  def self.rollup_sql(bucket:, since:, hosts: FLEET)
    "SELECT #{time_bucket(bucket)}, host, MIN(value) AS min_v, MAX(value) AS max_v, " \
    "AVG(value) AS avg_v, COUNT(*) AS n FROM metrics WHERE #{fleet_filter(since, hosts: hosts)} " \
    "GROUP BY bucket, host ORDER BY bucket DESC, host"
  end

  # One row per host over the whole window.
  def self.host_summary_sql(since:, hosts: FLEET)
    "SELECT host, MIN(value) AS min_v, MAX(value) AS max_v, AVG(value) AS avg_v, " \
    "COUNT(*) AS n FROM metrics WHERE #{fleet_filter(since, hosts: hosts)} GROUP BY host ORDER BY host"
  end

  # The continuous aggregate db/migrate/003 creates. The server folds new rows
  # into it each minute. The output names match rollup_sql, so the same views
  # and charts read both.
  HOURLY = "metrics_hourly".freeze
  # db/migrate/003 runs this text. After a change, drop the aggregate and
  # run bin/setup: 003 creates the aggregate when it is missing.
  HOURLY_DDL = <<~SQL.strip.freeze
    CREATE CONTINUOUS AGGREGATE #{HOURLY} ON metrics BUCKET '1h'
    AGGREGATE MIN(value) AS min_v, MAX(value) AS max_v, AVG(value) AS avg_v, COUNT(*) AS n
    GROUP BY host WITH (refresh_interval = '1m')
  SQL

  # Hourly buckets read from the aggregate, newest first, like rollup_sql.
  # `bucket >` drops the bucket at since. The raw scan's `timestamp >` drops
  # only a row at exactly since: with seeded on-the-hour rows the two charts
  # start at the same hour. An off-hour row in that first hour shows in the
  # raw chart only.
  def self.hourly_sql(since:, hosts: FLEET)
    hosts = hosts.map { |host| connection.quote(host) }.join(", ")
    "SELECT bucket, host, min_v, max_v, avg_v, n FROM #{HOURLY} WHERE host IN (#{hosts}) " \
    "AND bucket > #{NodeDB::SQL::Timeseries.epoch_ms(since)} ORDER BY bucket DESC, host"
  end

  # The server's row for the aggregate: refresh policy, watermark, rows
  # folded, buckets. nil when it does not exist.
  def self.hourly_state
    connection.select_all("SHOW CONTINUOUS AGGREGATES").to_a.find { |row| row["name"] == HOURLY }
  end

  # Folds rows the periodic refresh has not reached yet.
  def self.refresh_hourly!
    connection.execute("REFRESH CONTINUOUS AGGREGATE #{HOURLY}")
  end

  # Example usage:
  #   Metric.since(1.hour.ago).where(host: "web-01")
  #   Metric.until_time(Time.current).order(:timestamp)
end
