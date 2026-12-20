require "json"

# NodeDB's hash-chained audit log. Each entry stores prev_hash, the SHA-256
# of the entry before it. The SQL surface leaves out fields the hash
# covers, so the app cannot recompute a hash. The server recomputes entry n
# with VERIFY_AUDIT_CHAIN(n, n), and the app compares that hash with the
# prev_hash stored in entry n + 1. Only a superuser can read the log or run
# a check.
#
# An entry's detail can hold the text of a DDL statement.
# Detail never leaves this class: a DDL change shows its kind and object
# name only, and every other event shows nothing.
class AuditChain
  # Each check reads the whole log, so the page checks a window.
  WINDOW = 10
  ENTRIES_SQL = "SELECT seq, timestamp_us, event, source, detail, prev_hash " \
                "FROM _system.audit_log ORDER BY seq DESC LIMIT #{WINDOW}".freeze
  VERIFY_SQL = "VERIFY AUDIT CHAIN".freeze

  Link = Data.define(:seq, :at, :event, :source, :what, :prev_hash, :digest, :status)

  class << self
    def verify_sql(seq) = "SELECT VERIFY_AUDIT_CHAIN(#{Integer(seq)}, #{Integer(seq)})"

    # The newest WINDOW entries, newest first, each with its link status,
    # then the whole-chain check. A failed read returns { error: }.
    def read
      conn = ActiveRecord::Base.connection
      conn.uncached do
        newer = nil
        links = conn.select_all(ENTRIES_SQL).to_a.map do |row|
          result = JSON.parse(conn.select_value(verify_sql(row["seq"])).to_s)
          link(row, result, newer).tap { newer = row }
        end
        { links:, verify: verify(conn) }
      end
    rescue ActiveRecord::StatementInvalid, JSON::ParserError => e
      { error: message(e) }
    end

    # One entry's link. The server hash of the entry must be the newer
    # entry's prev_hash. A range the server did not check reports valid
    # with 0 entries, so a pass needs exactly 1 entry checked. The newest
    # entry read has no newer row. The server compares it with the live
    # tail hash only while it is still the newest entry in the log.
    def link_status(result, newer_prev_hash)
      return :broken unless result && result["valid"] == true && result["entries_checked"] == 1 && result["broken_at_seq"].nil?
      return :tail if newer_prev_hash.nil?

      result["last_hash"] == newer_prev_hash ? :linked : :broken
    end

    # VERIFY AUDIT CHAIN answers VALID with the entry count, or fails with
    # "audit chain broken at sequence N".
    def verify(conn)
      row = conn.select_one(VERIFY_SQL)
      { status: row["status"], entries: Integer(row["entries"]) }
    rescue ActiveRecord::StatementInvalid => e
      raise unless e.message.include?("audit chain broken")

      { status: "BROKEN", entries: nil, message: message(e) }
    end

    private

    def link(row, result, newer)
      Link.new(
        seq: Integer(row["seq"]),
        at: Time.at(0, Integer(row["timestamp_us"]), :usec).utc,
        event: row["event"],
        source: row["source"],
        what: what(row),
        prev_hash: row["prev_hash"].presence,
        digest: result["last_hash"].presence,
        status: link_status(result, newer && newer["prev_hash"].to_s)
      )
    end

    def what(row)
      return unless row["event"] == "ddl_change"

      detail = JSON.parse(row["detail"].to_s)
      return unless detail.is_a?(Hash)

      [ detail["descriptor_kind"], detail["descriptor_name"] ].compact.join(" ").presence
    rescue JSON::ParserError
      nil
    end

    def message(error)
      error.message.to_s.lines.first.to_s.sub(/\A(?:[A-Z]\w*::)+\w+:\s*/, "").sub(/\A(?:ERROR:|[0-9A-Z]{5}:)\s*/, "").strip.truncate(200)
    end
  end
end
