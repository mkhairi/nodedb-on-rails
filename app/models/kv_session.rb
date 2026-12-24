class KvSession < ApplicationRecord
  include NodeDB::KV

  self.table_name  = "kv_sessions"
  self.primary_key = :key

  COUNTER_KEY = "counter:docs_page_views".freeze
  RATE_GATE   = "api_calls".freeze
  RATE_LIMIT  = 5
  RATE_WINDOW = 60 # seconds

  # A statement equal to the read kv_get runs, shown on the key pane.
  def self.kv_get_sql(key)
    "SELECT key, value FROM #{quoted_table_name} WHERE key = #{connection.quote(key)} LIMIT 1"
  end

  # The text before the first colon. A key without one, or with nothing
  # before it, has no prefix.
  def self.prefix_of(key)
    key.include?(":") ? key.split(":", 2).first.presence : nil
  end

  # The statements below change state on every call, so they go through
  # `execute`. `select_value` answers a repeat from the query cache
  # without reaching NodeDB.

  def self.incr_sql(key, by = 1)
    "SELECT KV_INCR('#{table_name}', #{connection.quote(key)}, #{by.to_i})"
  end

  # Atomic server-side increment. Returns the new value.
  def self.incr!(key, by = 1)
    scalar(incr_sql(key, by)).to_i
  end

  def self.rate_check_sql(user)
    "SELECT RATE_CHECK('#{RATE_GATE}', #{connection.quote(user)}, #{RATE_LIMIT}, #{RATE_WINDOW})"
  end

  def self.rate_remaining_sql(user)
    "SELECT RATE_REMAINING('#{RATE_GATE}', #{connection.quote(user)}, #{RATE_LIMIT}, #{RATE_WINDOW})"
  end

  # Consumes one call from the user's budget. NodeDB raises once the
  # budget is spent, which is reported here as "allowed" => false.
  def self.rate_check!(user)
    json(scalar(rate_check_sql(user)))
  rescue ActiveRecord::StatementInvalid => e
    raise unless e.message.include?("rate limit exceeded")

    { "allowed" => false, "message" => e.message[/rate limit exceeded.*/] }
  end

  # Reads the budget without consuming it.
  def self.rate_remaining(user)
    json(scalar(rate_remaining_sql(user)))
  end

  def self.rate_reset!(user)
    json(scalar("SELECT RATE_RESET('#{RATE_GATE}', #{connection.quote(user)})"))
  end

  def self.scalar(sql)
    connection.execute(sql).to_a.first&.values&.first
  end
  private_class_method :scalar

  def self.json(value)
    value.is_a?(String) ? JSON.parse(value) : value
  end
  private_class_method :json
end
