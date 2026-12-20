require "test_helper"
require "socket"

# One KV key read over pgwire, native, RESP and HTTP. RESP is off on a
# default daemon: the live RESP read runs when NODEDB_RESP_PORT names a
# port, and the RESP codec runs against an in-process server either way.
class WireReadTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    skip_if_daemon_down!
    @key = "wire:test_#{SecureRandom.hex(3)}"
    put("héllo ✓ #{@key}")
  end

  teardown do
    ActiveRecord::Base.connection.execute("DELETE FROM kv_sessions WHERE key = #{q(@key)}") if @key
  end

  test "every protocol reads the same value" do
    legs = WireRead.all(@key).index_by(&:protocol)
    assert_equal %w[pgwire native RESP HTTP], legs.keys
    %w[pgwire native HTTP].each do |name|
      assert_nil legs[name].error, "#{name}: #{legs[name].error}"
      assert_equal "héllo ✓ #{@key}", legs[name].value, name
    end
    if WireRead.resp_port
      assert_nil legs["RESP"].error
      assert_equal "héllo ✓ #{@key}", legs["RESP"].value
    else
      assert_match(/RESP is off/, legs["RESP"].error)
    end
  end

  test "a SQL write shows in the next read over every protocol" do
    put("second")
    legs = WireRead.all(@key).reject(&:error)
    assert_operator legs.size, :>=, 3
    assert_equal [ "second" ], legs.map(&:value).uniq
  end

  test "the HTTP read revokes the API key it creates" do
    before = all_keys
    assert_nil WireRead.http(@key).error
    assert_revoked_one(all_keys.except(*before.keys))
  end

  test "a closed port gives that protocol an error, revokes its key and leaves the others" do
    with_env("NODEDB_HTTP_PORT" => "1") do
      before = all_keys
      legs = WireRead.all(@key).index_by(&:protocol)
      assert_match(/refused|closed|timed out/i, legs["HTTP"].error)
      assert_revoked_one(all_keys.except(*before.keys))
      assert_equal "héllo ✓ #{@key}", legs["pgwire"].value
    end
  end

  test "JSON-shaped and numeric values read back as the same text" do
    [ '{"a":1}', "42" ].each do |value|
      put(value)
      legs = WireRead.all(@key).reject(&:error)
      assert_operator legs.size, :>=, 3
      assert_equal [ value ], legs.map(&:value).uniq, value
    end
  end

  test "a leg without its env port is off when the app's daemon is off the default ports" do
    with_env("NODEDB_HTTP_PORT" => nil, "NODEDB_NATIVE_PORT" => nil, "NODEDB_PGWIRE_PORT" => nil) do
      with_config(host: "127.0.0.1", port: 7432) do
        assert_equal 7432, WireRead.send(:port, "NODEDB_PGWIRE_PORT", 6432, "pg")
        assert_nil WireRead.send(:port, "NODEDB_NATIVE_PORT", 6433, "native")
        assert_match(/HTTP is off: .*NODEDB_HTTP_PORT/, WireRead.http(@key).error)
      end
      with_config(host: "127.0.0.1", port: 6433, transport: "native") do
        assert_equal 6433, WireRead.send(:port, "NODEDB_NATIVE_PORT", 6433, "native")
        assert_equal 6432, WireRead.send(:port, "NODEDB_PGWIRE_PORT", 6432, "pg")
        assert_equal 6480, WireRead.send(:port, "NODEDB_HTTP_PORT", 6480)
      end
    end
  end

  test "RESP is off without a port" do
    with_env("NODEDB_RESP_PORT" => nil) do
      leg = WireRead.all(@key).find { |l| l.protocol == "RESP" }
      assert_match(/RESP is off/, leg.error)
      assert_nil leg.value
    end
  end

  test "the RESP client speaks the protocol to a server" do
    replies = { "AUTH" => "+OK", "SELECT" => "+OK", "GET" => "$15\r\nline\r\nbreak ✓", "TTL" => ":42" }
    with_fake_resp(replies) do |port|
      leg = WireRead.resp(@key, port: port)
      assert_nil leg.error
      assert_equal "line\r\nbreak ✓", leg.value
      assert_equal "TTL 42 s", leg.note
    end
    with_fake_resp(replies.merge("TTL" => ":-1")) do |port|
      assert_equal "no TTL", WireRead.resp(@key, port: port).note
    end
    with_fake_resp(replies.merge("GET" => "$-1", "TTL" => ":-2")) do |port|
      leg = WireRead.resp(@key, port: port)
      assert_nil leg.value
      assert_equal "no such key", leg.note
    end
    with_fake_resp(replies.merge("AUTH" => "-WRONGPASS invalid username-password pair")) do |port|
      assert_equal "WRONGPASS invalid username-password pair", WireRead.resp(@key, port: port).error
    end
    with_fake_resp(replies.merge("GET" => "$#{WireRead::MAX_BULK + 1}")) do |port|
      assert_match(/too long/, WireRead.resp(@key, port: port).error)
    end
  end

  private

  def q(value) = ActiveRecord::Base.connection.quote(value)

  def put(value)
    conn = ActiveRecord::Base.connection
    conn.execute("DELETE FROM kv_sessions WHERE key = #{q(@key)}")
    conn.execute("INSERT INTO kv_sessions (key, value) VALUES (#{q(@key)}, #{q(value)})")
  end

  # Every API key of the app's user, revoked or not, by key id.
  def all_keys
    user = ActiveRecord::Base.connection_db_config.configuration_hash.values_at(:user, :username).compact.first || "nodedb"
    ActiveRecord::Base.uncached { ActiveRecord::Base.connection.select_all("SHOW API KEYS FOR #{user}").to_a }
      .to_h { |row| [ row["key_id"], row["is_revoked"].to_s ] }
  end

  # The keys added since the first read: all revoked. A key that another
  # session adds between the two reads fails this check.
  def assert_revoked_one(added)
    assert_operator added.size, :>=, 1
    assert(added.values.all? { |revoked| revoked.start_with?("t") }, "unrevoked: #{added.inspect}")
  end

  # Minitest 6 ships no stub: swap WireRead's private config, then restore it.
  def with_config(hash)
    WireRead.singleton_class.class_eval do
      alias_method :real_config, :config
      define_method(:config) { hash }
    end
    yield
  ensure
    WireRead.singleton_class.class_eval do
      alias_method :config, :real_config
      remove_method :real_config
      private :config
    end
  end

  def with_env(vars)
    old = vars.keys.to_h { |k| [ k, ENV[k] ] }
    vars.each { |k, v| ENV[k] = v }
    yield
  ensure
    old.each { |k, v| ENV[k] = v }
  end

  # Answers each command by its name, one connection at a time.
  def with_fake_resp(replies)
    server = TCPServer.new("127.0.0.1", 0)
    thread = Thread.new do
      client = server.accept
      while (head = client.gets("\r\n"))
        args = Array.new(head[1..].to_i) { client.read(client.gets("\r\n")[1..].to_i + 2).chomp("\r\n") }
        client.write("#{replies.fetch(args.first.upcase)}\r\n")
      end
    rescue IOError, Errno::ECONNRESET
      nil
    ensure
      client&.close
    end
    yield server.addr[1]
  ensure
    thread&.kill
    server&.close
  end
end
