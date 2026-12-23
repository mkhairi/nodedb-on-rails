require "socket"
require "net/http"

# Reads one kv_sessions key over four wire protocols: pgwire, native, RESP
# and HTTP. Each read opens its own connection. The HTTP read creates its
# API key through the app's own connection. The time covers the read alone,
# after connect. HTTP checks the token inside it.
#
# The leg for the app's own transport uses the port of its AR config. The
# others take NODEDB_PGWIRE_PORT, NODEDB_NATIVE_PORT and NODEDB_HTTP_PORT,
# with NodeDB's defaults (6432, 6433, 6480) only while the app's daemon is
# on a default port. Off a default port, a leg without its env port is off:
# a default port can belong to another daemon, which then gets the password
# or the token. RESP is off on a default daemon and has no default port:
# NODEDB_RESP_PORT names it. A default of 6379 sends AUTH, with the
# password, to any Redis that listens there.
#
# HTTP takes only a Bearer token. The read creates an API key that expires
# in 60 s and revokes it after the read. The key reaches the HTTP request
# and revoke, never a Leg, a log or the page.
class WireRead
  Leg = Data.define(:protocol, :value, :ms, :error, :note) do
    def self.failed(protocol, error) = new(protocol:, value: nil, ms: nil, error:, note: nil)
  end

  TIMEOUT = 2 # seconds, for connect and for each read
  MAX_BULK = 1_000_000 # bytes in one RESP reply
  TABLE = "kv_sessions".freeze

  class << self
    def all(key) = [ pgwire(key), native(key), resp(key), http(key) ]

    def resp_port = ENV["NODEDB_RESP_PORT"].presence&.to_i

    # The pgwire port for a session that stays on pgwire under either
    # transport (RlsSession, TenantSession). An unknown port raises the error
    # of a lost connection, before any connect, so a page shows it the same way.
    def pgwire_port!
      port("NODEDB_PGWIRE_PORT", 6432, "pg") or
        raise PG::ConnectionBad, "The app's daemon is not on NodeDB's default ports. Set NODEDB_PGWIRE_PORT to its pgwire port."
    rescue ArgumentError => e
      raise PG::ConnectionBad, "The pgwire port is not a number: #{e.message}. Set NODEDB_PGWIRE_PORT to the daemon's pgwire port."
    end

    def sql(key) = "SELECT value FROM #{TABLE} WHERE key = #{ActiveRecord::Base.connection.quote(key)}"

    def pgwire(key)
      return off("pgwire", "NODEDB_PGWIRE_PORT") unless (to = port("NODEDB_PGWIRE_PORT", 6432, "pg"))

      conn = PG.connect(host: host, port: to, dbname: database, user: user, password: password, connect_timeout: TIMEOUT)
      value, ms = timed do
        conn.send_query(sql(key))
        conn.block(TIMEOUT) or raise IO::TimeoutError, "pgwire read"
        conn.get_last_result.values.dig(0, 0)
      end
      found("pgwire", value, ms)
    rescue StandardError => e
      Leg.failed("pgwire", message(e))
    ensure
      conn&.close
    end

    def native(key)
      return off("native", "NODEDB_NATIVE_PORT") unless (to = port("NODEDB_NATIVE_PORT", 6433, "native"))

      conn = NodeDB::Native::Connection.connect(host: host, port: to, database: database, username: user,
                                                password: password, connect_timeout: TIMEOUT, read_timeout: TIMEOUT)
      value, ms = timed { conn.run(sql(key)).values.dig(0, 0) }
      found("native", value, ms)
    rescue StandardError => e
      Leg.failed("native", message(e))
    ensure
      conn&.close
    end

    # AUTH, SELECT the collection, then GET and TTL. The protocol has no
    # default port, so a missing NODEDB_RESP_PORT turns the read off.
    def resp(key, port: resp_port)
      return Leg.failed("RESP", "RESP is off: start NodeDB with NODEDB_PORT_RESP and set NODEDB_RESP_PORT.") unless port

      sock = Socket.tcp(host, port, connect_timeout: TIMEOUT)
      sock.timeout = TIMEOUT
      call(sock, "AUTH", user, password) if password
      call(sock, "SELECT", TABLE)
      value, ms = timed { call(sock, "GET", key) }
      ttl = call(sock, "TTL", key).to_i
      note = value.nil? ? "no such key" : (ttl.negative? ? "no TTL" : "TTL #{ttl} s")
      Leg.new(protocol: "RESP", value: value&.force_encoding(Encoding::UTF_8), ms:, error: nil, note:)
    rescue StandardError => e
      Leg.failed("RESP", message(e))
    ensure
      sock&.close
    end

    def http(key)
      return off("HTTP", "NODEDB_HTTP_PORT") unless (to = port("NODEDB_HTTP_PORT", 6480))

      api_key = ActiveRecord::Base.connection.select_value("CREATE API KEY FOR #{user} EXPIRES 60")
      # nil proxy: the token never goes through http_proxy.
      body = Net::HTTP.start(host, to, nil, open_timeout: TIMEOUT, read_timeout: TIMEOUT) do |h|
        res, ms = timed do
          h.post("/v1/query", { sql: sql(key) }.to_json, "Content-Type" => "application/json",
                 "Accept" => "application/vnd.nodedb.v1+json", "Authorization" => "Bearer #{api_key}")
        end
        raise "HTTP #{res.code}: #{res.body.to_s[0, 200].gsub(api_key.to_s, 'ndb_…')}" unless res.is_a?(Net::HTTPSuccess)

        [ JSON.parse(res.body), ms ]
      end
      found("HTTP", body[0].dig("rows", 0, "value"), body[1])
    rescue StandardError => e
      Leg.failed("HTTP", message(e))
    ensure
      revoke(api_key)
    end

    private

    def config = ActiveRecord::Base.connection_db_config.configuration_hash
    def host = config[:host] || "127.0.0.1"
    def database = config[:dbname] || config[:database]
    def user = config[:user] || config[:username] || "nodedb"
    def password = config[:password]
    def own_transport = config[:transport].to_s == "native" ? "native" : "pg"
    def default_ports? = config[:port].blank? || [ 6432, 6433 ].include?(Integer(config[:port]))

    # The port for one leg, or nil when the leg is off.
    def port(var, default, transport = nil)
      return Integer(config[:port]) if transport == own_transport && config[:port].present?
      return Integer(ENV[var]) if ENV[var].present?

      default if default_ports?
    end

    def off(protocol, var)
      Leg.failed(protocol, "#{protocol} is off: the app's daemon is not on NodeDB's default ports. Set #{var}.")
    end

    def found(protocol, value, ms)
      Leg.new(protocol:, value: value&.to_s, ms:, error: nil, note: value.nil? ? "no such key" : nil)
    end

    def timed
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      result = yield
      [ result, ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - start) * 1000).round(1) ]
    end

    # The key id is the 11 characters between "ndb_" and ".", in the
    # base64url alphabet: "_" and "-" occur.
    def revoke(api_key)
      ActiveRecord::Base.connection.execute("REVOKE API KEY #{api_key[4, 11]}") if api_key&.match?(/\Andb_[A-Za-z0-9_-]{11}\./)
    rescue StandardError => e
      Rails.logger.warn("WireRead: API key not revoked: #{e.class}. It expires in 60 s.")
    end

    def call(sock, *args)
      sock.write("*#{args.size}\r\n" + args.map { |a| "$#{a.to_s.bytesize}\r\n#{a}\r\n" }.join)
      reply(sock)
    end

    # One reply: +simple, -error, :integer or $bulk. A nil bulk is nil.
    def reply(sock)
      line = sock.gets("\r\n", 1024)
      raise IOError, "RESP connection closed" unless line&.end_with?("\r\n")

      line = line.chomp("\r\n")
      case line[0]
      when "+", ":" then line[1..]
      when "-" then raise IOError, line[1..]
      when "$"
        size = Integer(line[1..], 10)
        return nil if size.negative?
        raise IOError, "RESP reply too long: #{size} bytes" if size > MAX_BULK

        data = sock.read(size + 2)
        raise IOError, "RESP connection closed" unless data&.bytesize == size + 2 && data.end_with?("\r\n")

        data.byteslice(0, size)
      else raise IOError, "unexpected RESP reply: #{line[0, 40]}"
      end
    end

    # The first line, without the adapter's prefix. Socket and HTTP text
    # arrives as binary: scrub it to UTF-8, or the view raises.
    def message(error)
      return "timed out after #{TIMEOUT} s" if error.is_a?(IO::TimeoutError) || error.is_a?(Timeout::Error)

      error.message.dup.force_encoding(Encoding::UTF_8).scrub.lines.first.to_s.strip
           .sub(/\A(?:ERROR:\s*|[0-9A-Z]{5}:\s*)/, "").truncate(200)
    end
  end
end
