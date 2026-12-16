# Proof that one station handled one event. The id comes from the station and
# the event, so a redelivered event finds its receipt again.
class FeedReceipt < ApplicationRecord
  self.table_name  = "feed_receipts"
  self.primary_key = "id"

  # One statement for the whole batch. A redelivery counts up and adds no row.
  # The times are one microsecond apart, so receipts sort in stream order.
  def self.save_batch!(station, events)
    now  = Time.current
    rows = events.each_with_index.map do |event, i|
      { id: "#{station}:#{event['offset']}:#{event['row_id']}", station: station, order_id: event["row_id"],
        event_type: event["event_type"], deliveries: 1, handled_at: now + Rational(i, 1_000_000) }
    end
    upsert_all(rows, unique_by: :id,
               on_duplicate: Arel.sql("deliveries = deliveries + 1, handled_at = EXCLUDED.handled_at"))
  end
end
