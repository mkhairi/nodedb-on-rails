require "test_helper"

# The server's hash-chained audit log. No SQL can alter the log, so the
# broken-link branches run on fabricated verify results.
class AuditChainTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  H1 = "a" * 64
  H2 = "b" * 64

  def result(**over) = { "valid" => true, "entries_checked" => 1, "broken_at_seq" => nil, "last_hash" => H1 }.merge(over.transform_keys(&:to_s))

  test "a link passes when the server's hash of an entry is the next entry's prev_hash" do
    assert_equal :linked, AuditChain.link_status(result, H1)
    assert_equal :tail, AuditChain.link_status(result, nil)
  end

  test "a link fails on a mismatch, an unchecked range or a reported break" do
    assert_equal :broken, AuditChain.link_status(result, H2)
    assert_equal :broken, AuditChain.link_status(result(entries_checked: 0), H1)
    assert_equal :broken, AuditChain.link_status(result(entries_checked: 0, last_hash: ""), nil)
    assert_equal :broken, AuditChain.link_status(result(entries_checked: 0, last_hash: ""), "")
    assert_equal :broken, AuditChain.link_status(result(entries_checked: 2), H1)
    assert_equal :broken, AuditChain.link_status(result(valid: false), H1)
    assert_equal :broken, AuditChain.link_status(result(valid: false), nil)
    assert_equal :broken, AuditChain.link_status(result(valid: false, broken_at_seq: 7), H1)
    assert_equal :broken, AuditChain.link_status(result(broken_at_seq: 7), H1)
    assert_equal :broken, AuditChain.link_status(nil, H1)
  end

  test "a broken chain shows the server's sequence, and other errors raise" do
    conn = Object.new
    def conn.select_one(_) = raise(ActiveRecord::StatementInvalid, "PG::InternalError: ERROR:  audit chain broken at sequence 7")
    assert_equal({ status: "BROKEN", entries: nil, message: "audit chain broken at sequence 7" }, AuditChain.verify(conn))

    def conn.select_one(_) = raise(ActiveRecord::StatementInvalid, "NodeDB::QueryError: XX001: audit chain broken at sequence 7")
    assert_equal "audit chain broken at sequence 7", AuditChain.verify(conn)[:message]

    def conn.select_one(_) = raise(ActiveRecord::StatementInvalid, "NodeDB::QueryError: 42501: permission denied: requires superuser")
    assert_raises(ActiveRecord::StatementInvalid) { AuditChain.verify(conn) }
  end

  test "read compares each server hash with the newer row's prev_hash" do
    row = ->(seq, prev) { { "seq" => seq, "timestamp_us" => "1700000000000000", "event" => "auth_success", "source" => "x", "detail" => "secret text", "prev_hash" => prev } }
    rows = [ row.("3", nil), row.("2", H2), row.("1", nil) ]
    chain = with_connection(select_all: ->(*) { rows }, select_value: ->(*) { result.to_json }, select_one: ->(*) { { "status" => "VALID", "entries" => "3" } }) { AuditChain.read }
    # seq 2: the newer row has no prev_hash. seq 1: the newer row holds H2, not H1.
    assert_equal [ [ 3, :tail ], [ 2, :broken ], [ 1, :broken ] ], chain[:links].map { |l| [ l.seq, l.status ] }
    assert_equal({ status: "VALID", entries: 3 }, chain[:verify])
    assert(chain[:links].none? { |l| l.to_h.values.include?("secret text") })
  end

  test "read returns the server's reason when it refuses" do
    refuse = ->(*) { raise ActiveRecord::StatementInvalid, "PG::InsufficientPrivilege: ERROR:  permission denied: requires superuser" }
    assert_equal({ error: "permission denied: requires superuser" }, with_connection(select_all: refuse) { AuditChain.read })
  end

  test "the newest entries link up, newest first" do
    skip_if_daemon_down!
    chain = AuditChain.read
    assert_nil chain[:error]
    links = chain[:links]
    assert_operator links.size, :>=, 2
    assert_operator links.size, :<=, AuditChain::WINDOW
    seqs = links.map(&:seq)
    assert_equal seqs.sort.reverse, seqs
    assert_equal (seqs.last..seqs.first).to_a.reverse, seqs, "the window holds every seq in its range"
    assert_equal :tail, links.first.status
    assert_equal [ :linked ], links.drop(1).map(&:status).uniq
    links.each_cons(2) { |newer, older| assert_equal newer.prev_hash, older.digest }
    assert_equal "VALID", chain[:verify][:status]
    assert_operator chain[:verify][:entries], :>=, seqs.first
  end

  test "the page names a DDL change by kind and object and never shows detail" do
    skip_if_daemon_down!
    tag = "ac_#{SecureRandom.hex(3)}"
    ActiveRecord::Base.connection.execute("CREATE COLLECTION #{tag}")
    ActiveRecord::Base.connection.execute("DROP COLLECTION #{tag}")
    links = AuditChain.read[:links]
    assert(links.any? { |l| l.event == "ddl_change" && l.what.to_s.include?(tag) }, links.map(&:what).inspect)
    assert(links.none? { |l| l.what.to_s.include?("sql_statement") || l.what.to_s.include?("CREATE") })
  end

  def with_connection(**methods)
    conn = ActiveRecord::Base.connection
    methods.each { |name, body| conn.define_singleton_method(name) { |*args| body.(*args) } }
    yield
  ensure
    methods.each_key { |name| conn.singleton_class.send(:remove_method, name) }
  end

  test "a non-superuser is refused every read" do
    skip_if_daemon_down!
    user = RlsUser.ensure_demo!.first
    user.session.send(:with_conn) do |conn|
      [ AuditChain::ENTRIES_SQL, AuditChain::VERIFY_SQL, AuditChain.verify_sql(1) ].each do |sql|
        error = assert_raises(StandardError) { conn.exec(sql) }
        assert_match(/superuser/, error.message, sql)
      end
    end
  end
end
