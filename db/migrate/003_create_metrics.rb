class CreateMetrics < ActiveRecord::Migration[8.0]
  # bin/setup skips a migration at its first "already exists" error. The checks
  # keep one existing object from leaving the rest out.
  def up
    create_timeseries :metrics, if_not_exists: true do |t|
      t.column :timestamp, "TIMESTAMP TIME_KEY"
      t.column :host,  :text
      t.column :value, :float
    end

    # Continuous aggregate over metrics: the server folds new rows into hourly
    # buckets per host, so a read never re-scans the raw rows. Not a
    # collection: SHOW COLLECTIONS omits it, and db/schema.rb does not dump it.
    execute Metric::HOURLY_DDL if Metric.hourly_state.nil?
  end

  def down
    execute "DROP CONTINUOUS AGGREGATE IF EXISTS #{Metric::HOURLY}"
    drop_collection :metrics, if_exists: true
  end
end
