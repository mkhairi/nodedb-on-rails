# One row per page view, on a columnar collection. Every INSERT carries
# `id`, and aggregates arrive as strings, so the readers below cast them.
class PageView < ApplicationRecord
  self.table_name  = "page_views"
  self.primary_key = "id"

  # The values db/seeds.rb writes and the form offers.
  COUNTRIES = %w[MY SG ID US].freeze
  DEVICES   = %w[desktop mobile tablet].freeze

  # A page view slower than this many milliseconds counts as slow.
  SLOW_MS = 500

  validates :path, :country, :device, presence: true
  # The path is the rest of a pane URL. Rails squeezes an empty segment and
  # the browser resolves . and .., so a path holding one never opens its pane.
  validates :path, length: { maximum: 200 }, format: {
    with: %r{\A(?:/|(?:/(?!\.{1,2}(?:/|\z))[^\s?#/]+)+)\z},
    message: "must start with / and hold no whitespace, ?, #, empty segment, or . or .. segment. Example: /docs/intro"
  }
  # The bounds keep the integer column and the float sums finite.
  validates :latency_ms, numericality: { greater_than_or_equal_to: 0, less_than: 1_000_000 }
  validates :bytes, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than: 2**31 }

  # Shown on the index page and run as written. The SQL has no aliases,
  # so the readers take each column by position.
  BY_COUNTRY_DEVICE_SQL = "SELECT country, device, COUNT(*), AVG(latency_ms), SUM(bytes) " \
                          "FROM page_views GROUP BY country, device".freeze
  SLOW_SQL = "SELECT COUNT(*) FROM page_views WHERE latency_ms > #{SLOW_MS}".freeze

  # One row per country and device.
  def self.by_country_device
    rows = connection.select_rows(BY_COUNTRY_DEVICE_SQL).map do |country, device, views, avg_ms, total_bytes|
      { country: country, device: device, views: views.to_i, avg_ms: avg_ms.to_f, bytes: total_bytes.to_f.round }
    end
    rows.sort_by { |row| [ row[:country].to_s, row[:device].to_s ] }
  end

  # One row per path. A country narrows the scan before the GROUP BY.
  def self.path_stats_sql(country: nil)
    filter = country ? " WHERE country = #{connection.quote(country)}" : ""
    "SELECT path, COUNT(*), MIN(latency_ms), AVG(latency_ms), MAX(latency_ms) " \
    "FROM page_views#{filter} GROUP BY path"
  end

  def self.path_stats(country: nil)
    rows = connection.select_rows(path_stats_sql(country: country)).map do |path, views, min_ms, avg_ms, max_ms|
      { path: path, views: views.to_i, min_ms: min_ms.to_f, avg_ms: avg_ms.to_f, max_ms: max_ms.to_f }
    end
    rows.sort_by { |row| row[:path].to_s }
  end

  # One path by country and device. A country narrows the scan.
  def self.path_breakdown_sql(path:, country: nil)
    filter = country ? " AND country = #{connection.quote(country)}" : ""
    "SELECT country, device, COUNT(*), AVG(latency_ms), MAX(latency_ms), SUM(bytes) " \
    "FROM page_views WHERE path = #{connection.quote(path)}#{filter} GROUP BY country, device"
  end

  def self.path_breakdown(path:, country: nil)
    rows = connection.select_rows(path_breakdown_sql(path: path, country: country)).map do |c, device, views, avg_ms, max_ms, total_bytes|
      { country: c, device: device, views: views.to_i, avg_ms: avg_ms.to_f, max_ms: max_ms.to_f, bytes: total_bytes.to_f.round }
    end
    rows.sort_by { |row| [ row[:country].to_s, row[:device].to_s ] }
  end

  # Load time in buckets of BUCKET_MS. A country narrows the scan. The chart
  # draws at most MAX_BUCKETS bars: the last one holds every slower view, so
  # one outlier cannot stretch it.
  BUCKET_MS   = 100
  MAX_BUCKETS = 30

  def self.latency_histogram_sql(country: nil)
    "SELECT FLOOR(latency_ms / #{BUCKET_MS}) AS bucket, COUNT(*) AS n " \
    "FROM page_views#{country_filter(country)} GROUP BY bucket ORDER BY bucket"
  end

  # Views per bucket, the bucket as the index, empty buckets included.
  def self.latency_histogram(country: nil)
    counts = Hash.new(0)
    connection.select_rows(latency_histogram_sql(country: country)).each do |bucket, n|
      counts[[ bucket.to_i, MAX_BUCKETS - 1 ].min] += n.to_i
    end
    counts.empty? ? [] : (0..counts.keys.max).map { |bucket| counts[bucket] }
  end

  # One query per percentile. With two approx_percentile calls on one column
  # in one SELECT, NodeDB returns the last call's value for both.
  def self.percentile_sql(fraction, country: nil)
    "SELECT approx_percentile(latency_ms, #{Float(fraction)}) FROM page_views#{country_filter(country)}"
  end

  # nil when no view matches.
  def self.percentile(fraction, country: nil)
    connection.select_value(percentile_sql(fraction, country: country))&.to_f
  end

  def self.country_filter(country) = country ? " WHERE country = #{connection.quote(country)}" : ""

  # Views over SLOW_MS: a filtered scan.
  def self.slow_count
    connection.select_value(SLOW_SQL).to_i
  end
end
