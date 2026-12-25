# NodeDB BITEMPORAL collection demo.
#
# Reads and writes are plain ActiveRecord on current upstream —
# transactional INSERT/DELETE persist on bitemporal collections, so
# create!/update!/destroy version normally. Time-travel reads come
# from the NodeDB::Bitemporal concern. `versions` and `history` return rows,
# and `as_of` returns read-only records.
class AuditLog < ApplicationRecord
  include NodeDB::Bitemporal

  self.table_name  = "audit_logs"
  self.primary_key = "id"

  before_create { self.id ||= SecureRandom.uuid }

  validates :actor, :action, :target, :recorded_at, presence: true

  # Kept as the app-facing write entry point (callers predate the
  # upstream fix that made plain create! safe here).
  def self.record!(attrs)
    create!(attrs)
  end

  # Statements that read the same rows as AuditLog.as_of(time) and
  # AuditLog.history(id), built here so the page prints them.
  def self.as_of_sql(ms)
    "SELECT * FROM #{table_name} AS OF SYSTEM TIME #{Integer(ms)}"
  end

  def self.versions_sql
    "SELECT * FROM #{table_name} AS OF SYSTEM TIME NULL"
  end

  def self.history_sql(id)
    "SELECT * FROM #{table_name} AS OF SYSTEM TIME NULL WHERE #{primary_key} = #{connection.quote(id)}"
  end

  # Rows as they stood at a system time, oldest entry first.
  def self.rows_as_of(ms)
    connection.select_all(as_of_sql(ms)).to_a.sort_by { |row| row["recorded_at"].to_s }
  end

  # Every committed version of one entry, oldest first, tombstones hidden.
  def self.trail(id)
    history(id)
  end
end
