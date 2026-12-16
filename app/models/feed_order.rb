# An order in the live feed. Each write on this collection sends one event to
# the change stream that FeedStation reads.
class FeedOrder < ApplicationRecord
  self.table_name  = "feed_orders"
  self.primary_key = "id"

  STATUSES  = %w[placed cooking ready delivered].freeze
  CUSTOMERS = %w[Aina Ben Chitra Daniel Elif Farid Grace Hana].freeze

  class << self
    # Places count orders with one INSERT and returns their ids. The times are
    # one microsecond apart, so the orders sort the way they arrived.
    def place!(count = 1)
      now  = Time.current
      rows = Array.new(count) do |i|
        { id: "o-#{SecureRandom.hex(4)}", customer: CUSTOMERS.sample, total: rand(800..9_900).to_d / 100,
          status: STATUSES.first, placed_at: now + Rational(i, 1_000_000) }
      end
      insert_all!(rows)
      rows.pluck(:id)
    end

    # Moves one order to the next status. Returns false when the order is not
    # at the step before, so a stale button changes nothing.
    def advance!(id, to)
      step = STATUSES.index(to).to_i
      raise ArgumentError, "Status must be one of #{STATUSES.drop(1).join(', ')}." unless step.positive?

      where(id: id, status: STATUSES[step - 1]).update_all(status: to) == 1
    end
  end

  # The status that advance! accepts next, or nil for a delivered order.
  def next_status = STATUSES[STATUSES.index(status).to_i + 1]
end
