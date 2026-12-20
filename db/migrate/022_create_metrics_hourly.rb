# Continuous aggregate over the metrics timeseries collection: the server
# folds new rows into hourly buckets per host, so a read never re-scans
# the raw rows. Not a collection: SHOW COLLECTIONS omits it, and
# db/schema.rb does not dump it. NodeDB has no IF NOT EXISTS for it, so
# bin/setup skips a rerun on the "already exists" error.
class CreateMetricsHourly < ActiveRecord::Migration[8.0]
  def up
    execute Metric::HOURLY_DDL
  end

  def down
    execute "DROP CONTINUOUS AGGREGATE IF EXISTS #{Metric::HOURLY}"
  end
end
