# Live order feed: orders, receipts, and a change stream with one consumer
# group per station. The schema dump holds no change stream, so a schema load
# alone leaves it out. FeedStation.ensure! creates it again, and so does
# db/seeds.rb.
# Inside a transaction block NodeDB does not find the new change stream when
# it creates the consumer groups, so this migration turns the db:migrate
# transaction off.
class CreateOrderFeed < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  # bin/setup skips a migration at its first "already exists" error. The checks
  # keep one existing collection from leaving the rest out.
  def up
    present = connection.collections

    unless present.include?("feed_orders")
      create_document_strict :feed_orders do |t|
        t.column :id,        "TEXT PRIMARY KEY"
        t.column :customer,  :text
        t.column :total,     :decimal
        t.column :status,    :text
        t.column :placed_at, :datetime
      end
    end

    unless present.include?("feed_receipts")
      create_document_strict :feed_receipts do |t|
        t.column :id,         "TEXT PRIMARY KEY"
        t.column :station,    :text
        t.column :order_id,   :text
        t.column :event_type, :text
        t.column :deliveries, :integer
        t.column :handled_at, :datetime
      end
    end

    FeedStation.ensure!
  end

  def down
    FeedStation.drop!
    drop_collection :feed_receipts, if_exists: true
    drop_collection :feed_orders,   if_exists: true
  end
end
