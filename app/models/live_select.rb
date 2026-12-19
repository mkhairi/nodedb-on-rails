# Watches one collection with LIVE SELECT and pushes each change to the
# browsers on the "live_<collection>" Turbo stream.
#
# The subscription lives on its own pgwire connection, held by one thread:
# - NodeDB sends a change only after a simple-protocol query on that session.
#   It never pushes to an idle session, and a bound query never carries one.
#   So the thread runs "SELECT 1" every INTERVAL and reads what queued.
# - NodeDB does not parse CANCEL LIVE SELECT. Closing the connection is the
#   only way to end the subscription.
# - The native client cannot receive pushes. Under the native transport the
#   listener needs NODEDB_PGWIRE_PORT.
#
# A change names the row, not its values, so the browser re-reads the list.
class LiveSelect
  INTERVAL = 0.5
  RETRY    = 5

  # Off in tests unless a test turns it on: the listener holds a connection.
  class_attribute :enabled, default: !Rails.env.test?

  @listeners = {}
  @lock = Mutex.new

  class << self
    # Starts the listener for table once per process.
    # Returns :on, :off (disabled) or :needs_pgwire.
    def start(table, enabled: self.enabled)
      return :off unless enabled
      params = pg_params or return :needs_pgwire
      @lock.synchronize { @listeners[table] ||= new(table, params).tap(&:run) }
      :on
    end

    def subscribed?(table) = @lock.synchronize { @listeners[table]&.subscribed? }

    def stop = @lock.synchronize { @listeners.each_value(&:stop).clear }

    # pgwire connection parameters, or nil when none is known.
    def pg_params(config = ActiveRecord::Base.connection_db_config.configuration_hash, env = ENV)
      port = config[:transport].to_s == "native" ? env["NODEDB_PGWIRE_PORT"] : config[:port] || 6432
      return unless port

      { host: config[:host], port: port.to_i, dbname: config[:database],
        user: config[:username], password: config[:password] }.compact
    end

    # "INSERT:a1;cursor=..." -> ["INSERT", "a1"]
    def parse(extra) = extra.split(";", 2).first.split(":", 2)
  end

  def initialize(table, params)
    @table, @params = table, params
  end

  def subscribed? = @subscribed == true

  def run
    @thread = Thread.new do
      loop do
        listen
      rescue PG::Error => e
        Rails.logger.warn("LiveSelect #{@table}: #{e.message.strip}, retry in #{RETRY} s")
        sleep RETRY
      end
    end
  end

  def stop
    @thread&.kill
    @conn&.close unless @conn&.finished?
  end

  private

  def listen
    @subscribed = false
    @conn&.close unless @conn&.finished?
    @conn = PG.connect(**@params)
    @conn.exec("LIVE SELECT * FROM #{@conn.quote_ident(@table)}")
    @subscribed = true
    loop do
      @conn.exec("SELECT 1")
      while (change = @conn.notifies)
        broadcast(*self.class.parse(change[:extra]))
      end
      sleep INTERVAL
    end
  end

  def broadcast(op, id)
    Rails.application.executor.wrap do
      Turbo::StreamsChannel.broadcast_replace_to(
        "live_#{@table}", target: "live-#{@table}", partial: "shared/live",
        locals: { table: @table, state: :on, op:, id:, at: Time.current }
      )
    end
  end
end
