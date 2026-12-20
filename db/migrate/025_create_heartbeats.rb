# Schemaless collection for the heartbeat rows a cron schedule writes each
# minute. The topic, its consumer groups and the schedule are demo-managed
# (Dispatch.demo.ensure!): db/schema.rb does not dump them.
class CreateHeartbeats < ActiveRecord::Migration[8.0]
  def up
    create_collection :heartbeats
  end

  def down
    execute "DROP SCHEDULE heartbeat" rescue nil
    drop_collection :heartbeats, if_exists: true
  end
end
