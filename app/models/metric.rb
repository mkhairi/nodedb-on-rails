class Metric < ApplicationRecord
  include NodeDB::Timeseries

  self.primary_key = nil

  # The collection declares its TIME_KEY column as `timestamp`, the name
  # `NodeDB::SQL::Timeseries` filters on. `ts` is the user-facing accessor
  # and always returns a Time: the native transport hands the attribute
  # back as `[microseconds]`, and native decoding is on hold upstream of
  # this app.
  def ts
    self.class.time_from(self[:timestamp])
  end

  # A timestamp column or a time_bucket() value as a Time, on either
  # transport.
  def self.time_from(value)
    case value
    when Array  then Time.at(0, value.first, :usec).utc
    when String then Time.zone.parse(value).utc
    else value
    end
  end

  # The hosts db/seeds.rb writes telemetry for.
  FLEET   = %w[web-01 web-02 db-01].freeze
  BUCKETS = ["1 hour", "6 hours", "1 day"].freeze

  def self.fleet_filter(since)
    hosts = FLEET.map { |host| connection.quote(host) }.join(", ")
    "host IN (#{hosts}) AND #{NodeDB::SQL::Timeseries.since_clause(since)}"
  end

  # Downsampled view: one row per bucket and host.
  def self.rollup_sql(bucket:, since:)
    "SELECT #{time_bucket(bucket)}, host, MIN(value) AS min_v, MAX(value) AS max_v, " \
    "AVG(value) AS avg_v, COUNT(*) AS n FROM metrics WHERE #{fleet_filter(since)} " \
    "GROUP BY bucket, host ORDER BY bucket DESC, host"
  end

  # One row per host over the whole window.
  def self.host_summary_sql(since:)
    "SELECT host, MIN(value) AS min_v, MAX(value) AS max_v, AVG(value) AS avg_v, " \
    "COUNT(*) AS n FROM metrics WHERE #{fleet_filter(since)} GROUP BY host ORDER BY host"
  end

  # Example usage:
  #   Metric.since(1.hour.ago).where(host: "web-01")
  #   Metric.until_time(Time.current).order(:timestamp)
end
