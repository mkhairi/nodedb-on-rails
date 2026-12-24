# Watches one collection with LIVE SELECT and pushes each change to the
# browsers on the "live_<collection>" Turbo stream.
#
# The subscription lives on its own pgwire connection, held by one thread:
# - NodeDB sends a change only with the response to a query on that session,
#   simple or extended protocol. It never pushes to an idle session. So the
#   thread runs "SELECT 1" every INTERVAL and reads what queued.
# - Closing the connection ends the subscription. CANCEL LIVE SELECT <id>
#   ends one and keeps the connection, which the thread does not need.
# - The native client cannot receive pushes. Under the native transport the
#   listener needs NODEDB_PGWIRE_PORT.
#
# A change names the row, not its values, so the browser re-reads the list.
class LiveSelect
  INTERVAL = 0.5

  # Off in tests unless a test turns it on: the listener holds a connection.
  class_attribute :enabled, default: !Rails.env.test?
  # Seconds between reconnects after an error.
  class_attribute :retry_after, default: 5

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
      port = config[:transport].to_s == "native" ? env["NODEDB_PGWIRE_PORT"].presence : config[:port] || 6432
      return unless port

      { host: config[:host], port: port.to_i, dbname: config[:dbname] || config[:database],
        user: config[:user] || config[:username], password: config[:password] }.compact
    end

    # "INSERT:a1;cursor=..." -> ["INSERT", "a1"]. An odd payload gives fewer parts.
    def parse(extra) = extra.to_s.split(";", 2).first.to_s.split(":", 2)
  end

  def initialize(table, params)
    @table, @params = table, params
  end

  def subscribed? = @subscribed == true

  # Any error closes the connection and subscribes again: a dead thread would
  # leave the page saying "watching" with nothing arriving.
  def run
    @thread = Thread.new do
      loop do
        listen
      rescue StandardError => e
        @subscribed = false
        Rails.logger.warn("LiveSelect #{@table}: #{e.class}: #{e.message.strip}, retry in #{retry_after} s")
        sleep retry_after
      end
    ensure
      @conn&.close unless @conn&.finished?
    end
  end

  def alive? = @thread&.alive?

  # The thread closes its own connection on the way out.
  def stop
    @thread&.kill
    @thread&.join(2)
  end

  private

  def listen
    @subscribed = false
    @conn&.close unless @conn&.finished?
    @conn = PG.connect(connect_timeout: 5, **@params)
    @conn.exec("LIVE SELECT * FROM #{@conn.quote_ident(@table)}")
    @subscribed = true
    # Changes made while the connection was down are not replayed.
    broadcast("RESUBSCRIBED") if @resubscribed
    @resubscribed = true
    loop do
      @conn.exec("SELECT 1")
      while (change = @conn.notifies)
        broadcast(*self.class.parse(change[:extra]))
      end
      sleep INTERVAL
    end
  end

  def broadcast(op = nil, id = nil)
    Rails.application.executor.wrap do
      Turbo::StreamsChannel.broadcast_replace_to(
        "live_#{@table}", target: "live-#{@table}", partial: "shared/live",
        locals: { table: @table, state: :on, op:, id:, at: Time.current }
      )
    end
  end
end
