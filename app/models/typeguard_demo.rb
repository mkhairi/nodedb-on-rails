# Schema-graduation demo over one collection, profiles. It starts
# schemaless; a typeguard adds write-time validation (types, REQUIRED,
# CHECK, DEFAULT) while unknown fields still pass. CONVERT COLLECTION
# graduates the guarded fields into a strict schema, after which unknown
# fields are rejected.
#
# All statements run over the app's own connection. Typeguards are
# write-time validation, not RLS, so they apply to this connection too.
# Not an AR model: the collection's shape changes at runtime (schemaless
# -> strict), which AR's cached schema does not track.
class TypeguardDemo
  COLLECTION = "profiles".freeze

  GUARD_SQL = "CREATE TYPEGUARD ON profiles (" \
              "email STRING REQUIRED CHECK (email LIKE '%@%.%'), " \
              "age INT CHECK (age >= 0 AND age <= 150), " \
              "role STRING DEFAULT 'user')".freeze

  LIST_SQL = "SELECT id, email, age, role FROM profiles".freeze

  # Guarded fields the add form writes. role is omitted when blank, so the
  # typeguard DEFAULT fills it; graduation needs every stored field
  # declared, so the form never writes an unguarded field.
  FIELDS = %w[email age role].freeze

  class << self
    def conn = ActiveRecord::Base.connection

    # Create the typeguard if the collection has none (first visit, or a
    # schema-load path that created the bare collection). Idempotent.
    def ensure!
      conn.execute(GUARD_SQL) if typeguards.empty?
    end

    # Drop and recreate the schemaless collection with its typeguard, so
    # the demo is repeatable after graduation.
    def reset!
      conn.execute("DROP COLLECTION IF EXISTS #{COLLECTION} PURGE")
      conn.execute("CREATE COLLECTION #{COLLECTION}")
      conn.execute(GUARD_SQL)
    end

    # CONVERT the guarded fields into a strict schema. Returns nil on
    # success, or the server's error (a stray unguarded field in any row
    # fails the conversion, which the demo never writes).
    def graduate!
      conn.execute("CONVERT COLLECTION #{COLLECTION} TO document_strict")
      nil
    rescue ActiveRecord::StatementInvalid => e
      server_error(e)
    end

    def strict?
      row = conn.execute("DESCRIBE #{COLLECTION}").to_a.find { |r| r["field"] == "__storage" }
      row && row["type"].to_s.include?("strict")
    end

    def typeguards
      conn.execute("SHOW TYPEGUARD ON #{COLLECTION}").to_a
    rescue ActiveRecord::StatementInvalid
      []
    end

    # The real columns after graduation (DESCRIBE, minus the storage meta
    # rows).
    def columns
      conn.execute("DESCRIBE #{COLLECTION}").to_a
        .reject { |r| %w[__storage document].include?(r["field"]) }
    end

    def rows
      conn.execute("#{LIST_SQL} ORDER BY id").to_a
    end

    def count
      conn.select_value("SELECT COUNT(*) FROM #{COLLECTION}").to_i
    end

    # Insert a profile with the present guarded fields. Returns nil on
    # success, or the server's rejection message (REQUIRED, type, CHECK).
    def add!(attrs)
      present = FIELDS.select { |f| attrs[f].to_s != "" }
      id = SecureRandom.uuid
      cols = [ "id", *present ].join(", ")
      vals = [ conn.quote(id), *present.map { |f| quote_field(f, attrs[f]) } ].join(", ")
      conn.execute("INSERT INTO #{COLLECTION} (#{cols}) VALUES (#{vals})")
      nil
    rescue ActiveRecord::StatementInvalid => e
      server_error(e)
    end

    private

    # The server's own message, without the adapter's class or SQLSTATE
    # prefix (pgwire leads with "ERROR:", native with the SQLSTATE).
    def server_error(error)
      (error.cause || error).message.lines.first.to_s.strip
        .sub(/\A(?:ERROR:\s*|[0-9A-Z]{5}:\s*)/, "")
    end

    # age: a valid integer goes unquoted so the typeguard sees INT; a
    # non-numeric value stays a quoted string, so the guard rejects it as
    # "must be INT, got STRING" — the rejection the demo shows.
    def quote_field(field, value)
      if field == "age"
        n = Integer(value.to_s, 10, exception: false)
        n ? n.to_s : conn.quote(value.to_s)
      else
        conn.quote(value.to_s)
      end
    end
  end
end
