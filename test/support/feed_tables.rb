# Swaps in fresh feed collections and a fresh stream for each test, so the
# demo orders and the positions of its consumer groups stay untouched.
module FeedTables
  extend ActiveSupport::Concern

  included do
    setup do
      skip_if_daemon_down!
      @saved = [ FeedOrder.table_name, FeedReceipt.table_name, FeedStation.stream ]
      tag    = SecureRandom.hex(4)
      FeedOrder.table_name   = "test_feed_orders_#{tag}"
      FeedReceipt.table_name = "test_feed_receipts_#{tag}"
      FeedStation.stream     = "test_feed_events_#{tag}"
      conn.create_document_strict(FeedOrder.table_name.to_sym) do |t|
        t.column :id,        "TEXT PRIMARY KEY"
        t.column :customer,  :text
        t.column :total,     :decimal
        t.column :status,    :text
        t.column :placed_at, :datetime
      end
      conn.create_document_strict(FeedReceipt.table_name.to_sym) do |t|
        t.column :id,         "TEXT PRIMARY KEY"
        t.column :station,    :text
        t.column :order_id,   :text
        t.column :event_type, :text
        t.column :deliveries, :integer
        t.column :handled_at, :datetime
      end
      FeedStation.ensure!
    end

    teardown do
      next unless @saved

      FeedStation.drop! rescue nil
      [ FeedOrder, FeedReceipt ].each { |model| conn.execute("DROP COLLECTION #{model.table_name} PURGE") rescue nil }
      FeedOrder.table_name, FeedReceipt.table_name, FeedStation.stream = @saved
    end
  end

  def conn = ActiveRecord::Base.connection
end
