# Stored procedures and a trigger over two document_strict collections.
# move_stock checks the source bin with IF and refuses with RAISE
# EXCEPTION. receive_pallets adds stock in a FOR loop. The stock_audit
# trigger writes a stock_moves row after each committed stock change.
#
# Not an AR model: the demo runs CALL and routine DDL, which AR does not
# express. The routines are created with CREATE OR REPLACE, so installing
# them again is harmless.
class Warehouse
  SKUS = { "bolts" => "Bolts M8", "nuts" => "Nuts M8", "washers" => "Washers M8" }.freeze
  SEED = { "bolts" => 40, "nuts" => 5, "washers" => 0 }.freeze
  MAX_AMOUNT = 1000
  MAX_PALLETS = 5

  # ASYNC, the default: it fires after commit, for direct writes and for
  # writes inside a CALL. A transaction sends one event per changed row,
  # so a FOR loop's updates to one row arrive as one net change.
  TRIGGER_SQL = <<~SQL.strip.freeze
    CREATE OR REPLACE TRIGGER stock_audit AFTER UPDATE ON stock_items FOR EACH ROW
    BEGIN
      INSERT INTO stock_moves (id, sku, old_qty, new_qty, moved_at)
      VALUES (NEW.id || '-' || CAST(NOW() AS TEXT), NEW.id, OLD.qty, NEW.qty, NOW());
    END;
  SQL

  MOVE_SQL = <<~SQL.strip.freeze
    CREATE OR REPLACE PROCEDURE move_stock(from_sku TEXT, to_sku TEXT, amount INT)
    BEGIN
      DECLARE have INT;
      SELECT qty INTO have FROM stock_items WHERE id = from_sku;
      IF have IS NULL OR have < amount THEN
        RAISE EXCEPTION 'not enough stock';
      END IF;
      UPDATE stock_items SET qty = qty - amount WHERE id = from_sku;
      UPDATE stock_items SET qty = qty + amount WHERE id = to_sku;
    END;
  SQL

  RECEIVE_SQL = <<~SQL.strip.freeze
    CREATE OR REPLACE PROCEDURE receive_pallets(sku TEXT, pallets INT, per_pallet INT)
    BEGIN
      FOR i IN 1..pallets LOOP
        UPDATE stock_items SET qty = qty + per_pallet WHERE id = sku;
      END LOOP;
    END;
  SQL

  ROUTINES = [ TRIGGER_SQL, MOVE_SQL, RECEIVE_SQL ].freeze
  ITEMS_SQL = "SELECT id, name, qty FROM stock_items ORDER BY id".freeze
  MOVES_SQL = "SELECT sku, old_qty, new_qty, moved_at FROM stock_moves ORDER BY moved_at DESC LIMIT 20".freeze

  class << self
    def conn = ActiveRecord::Base.connection

    # Seed and install on first visit. Idempotent.
    def ensure!
      seed! if count.zero?
      install! unless procedures.size == 2 && triggers.any?
    end

    # Back to the seeded stock with an empty audit log. The trigger fires
    # on UPDATE only, so the DELETE and the INSERT write no audit row.
    def reset!
      conn.execute("DELETE FROM stock_moves")
      conn.execute("DELETE FROM stock_items")
      seed!
      install!
    end

    # CALL move_stock. Returns nil, or the error to show: a bad input, or
    # the procedure's RAISE EXCEPTION.
    def move!(from, to, amount)
      amount = whole(amount)
      error = sku_error(from, to) || amount_error("Amount", amount, MAX_AMOUNT)
      return error if error

      call("CALL move_stock(#{conn.quote(from)}, #{conn.quote(to)}, #{amount})", 2)
    end

    # CALL receive_pallets: the FOR loop adds per_pallet once per pallet.
    def receive!(sku, pallets, per_pallet)
      pallets, per_pallet = whole(pallets), whole(per_pallet)
      error = sku_error(sku) || amount_error("Pallets", pallets, MAX_PALLETS) ||
              amount_error("Per pallet", per_pallet, MAX_AMOUNT)
      return error if error

      call("CALL receive_pallets(#{conn.quote(sku)}, #{pallets}, #{per_pallet})", 1)
    end

    def items = conn.select_all(ITEMS_SQL).to_a
    def moves = conn.select_all(MOVES_SQL).to_a
    def count = conn.select_value("SELECT COUNT(*) FROM stock_items").to_i

    def triggers
      conn.select_all("SHOW TRIGGERS").to_a.select { |row| row["collection"] == "stock_items" }
    end

    def procedures
      conn.select_all("SHOW PROCEDURES").to_a.select { |row| %w[move_stock receive_pallets].include?(row["name"]) }
    end

    private

    def seed!
      values = SEED.map { |sku, qty| "(#{conn.quote(sku)}, #{conn.quote(SKUS.fetch(sku))}, #{qty})" }.join(", ")
      conn.execute("INSERT INTO stock_items (id, name, qty) VALUES #{values}")
    end

    def install!
      ROUTINES.each { |sql| conn.execute(sql) }
    end

    # Runs the CALL, then waits for the trigger's audit rows, so the page
    # that follows shows them. The trigger delivers in about 0.1 s.
    # ponytail: a 2 s poll in the request. Use a push channel if it lags.
    def call(sql, audit_rows)
      before = moves_count
      conn.execute(sql)
      await_moves(before + audit_rows)
      nil
    rescue ActiveRecord::StatementInvalid => e
      server_error(e)
    end

    # Uncached: the query cache would answer the poll from its first read.
    def await_moves(want, timeout: 2)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      sleep 0.05 until moves_count >= want || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    end

    def moves_count
      ActiveRecord::Base.uncached { conn.select_value("SELECT COUNT(*) FROM stock_moves").to_i }
    end

    def whole(value) = Integer(value.to_s, 10, exception: false)

    def sku_error(*skus)
      return "SKU must be one of #{SKUS.keys.join(', ')}." unless skus.all? { |sku| SKUS.key?(sku) }

      "Pick two different SKUs." if skus.size == 2 && skus.uniq.size == 1
    end

    def amount_error(label, value, max)
      "#{label} must be a whole number from 1 to #{max}." unless value&.between?(1, max)
    end

    # The server's own message, without the adapter's prefix (pgwire leads
    # with "ERROR:", native with the SQLSTATE) or the RAISE wrapper.
    def server_error(error)
      (error.cause || error).message.lines.first.to_s.strip
        .sub(/\A(?:ERROR:\s*|[0-9A-Z]{5}:\s*)/, "")
        .sub(/\A(?:bad request: )?raised exception: /, "")
    end
  end
end
