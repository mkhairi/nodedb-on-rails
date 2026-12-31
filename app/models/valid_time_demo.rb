# Valid-time demo over the bitemporal rate_plans collection. Each plan
# carries an effective date on the valid-time axis (_ts_valid_from), set
# at write time. Reads take AS OF VALID TIME ("what was in effect on
# date X") beside AS OF SYSTEM TIME ("what we had recorded by then"), and
# the two combine.
#
# Not an AR model: writes set the synthetic _ts_valid_from column and
# reads use AS OF clauses, neither of which AR expresses. Seeded with
# dates relative to now, so the demo stays current.
class ValidTimeDemo
  COLLECTION = "rate_plans".freeze
  DAY_MS = 86_400_000

  # [id, plan, price] with the effective offset in days from now
  # (negative = past, positive = future). Pro also gets a later price
  # correction, which adds a second system-time version. Pro is seeded
  # last so its system time is the newest: "before the correction" then
  # still shows the other plans, not only the rows written before Pro.
  SEED = [
    { id: "starter", plan: "Starter",    price: 10,  effective_days: -90 },
    { id: "ent",     plan: "Enterprise", price: 100, effective_days: 30 },
    { id: "pro",     plan: "Pro",        price: 30,  effective_days: -30, corrected_price: 35 }
  ].freeze

  LIST_SQL = "SELECT id, plan, price FROM rate_plans".freeze
  VERSIONS_SQL = "SELECT id, plan, price, _ts_system, _ts_valid_from FROM rate_plans " \
                 "AS OF SYSTEM TIME NULL ORDER BY _ts_valid_from, _ts_system".freeze

  class << self
    def conn = ActiveRecord::Base.connection

    # Seed on first visit. Re-seed when the relative dates have gone
    # stale (no future-effective plan is left), so "future plan stays
    # hidden" keeps holding.
    def ensure!
      return seed! if count.zero?

      now = Time.current.to_i * 1000
      reset! if versions.none? { |v| v["_ts_valid_from"].to_i > now }
    end

    def reset!
      conn.execute("DROP COLLECTION IF EXISTS #{COLLECTION} PURGE")
      conn.execute("CREATE COLLECTION #{COLLECTION} (id TEXT PRIMARY KEY, plan TEXT, price INT) " \
                   "WITH (engine='document_strict', bitemporal=true)")
      seed!
    end

    def seed!
      now = Time.current.to_i * 1000
      SEED.each do |row|
        valid_from = now + (row[:effective_days] * DAY_MS)
        conn.execute("INSERT INTO #{COLLECTION} (id, plan, price, _ts_valid_from) " \
                     "VALUES (#{conn.quote(row[:id])}, #{conn.quote(row[:plan])}, #{row[:price]}, #{valid_from})")
        if row[:corrected_price]
          sleep 0.01 # a distinct system time for the correction version
          conn.execute("UPDATE #{COLLECTION} SET price = #{row[:corrected_price]}, _ts_valid_from = #{valid_from} " \
                       "WHERE id = #{conn.quote(row[:id])}")
        end
      end
    end

    # The SELECT behind the list, so the page can print it. system_ms
    # adds the system-time axis; both are epoch ms.
    def plans_sql(valid_ms, system_ms = nil)
      system = system_ms ? "AS OF SYSTEM TIME #{Integer(system_ms)} " : ""
      "#{LIST_SQL} #{system}AS OF VALID TIME #{Integer(valid_ms)} ORDER BY price, id"
    end

    # Plans in effect at a valid-time instant, as recorded by a system
    # time (or now).
    def plans_as_of(valid_ms, system_ms = nil)
      conn.execute(plans_sql(valid_ms, system_ms)).to_a
    rescue ActiveRecord::StatementInvalid
      []
    end

    # Every version, with both temporal axes.
    def versions
      conn.execute(VERSIONS_SQL).to_a
    end

    # The system time just before the price correction: the first
    # version of the one plan that has more than one. Reading as of this
    # time shows the earlier price. nil before a correction exists.
    def before_correction_ms
      corrected = versions.group_by { |v| v["id"] }.values.find { |rows| rows.size > 1 }
      corrected&.min_by { |v| v["_ts_system"].to_i }&.dig("_ts_system")&.to_i
    end

    def count
      conn.select_value("SELECT COUNT(*) FROM #{COLLECTION}").to_i
    end
  end
end
