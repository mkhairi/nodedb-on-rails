require "test_helper"

# A durable topic with consumer groups, and a cron schedule that writes a
# heartbeat row. Each test runs on its own topic, groups, schedule and
# collection, dropped afterwards.
class DispatchTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    skip_if_daemon_down!
    tag = SecureRandom.hex(3)
    @dispatch = Dispatch.new(topic: "t_#{tag}", groups: [ "ga_#{tag}", "gb_#{tag}" ], schedule: "hb_#{tag}", beats: "beats_#{tag}")
    ActiveRecord::Base.connection.execute("CREATE COLLECTION #{@dispatch.beats}")
    @dispatch.ensure!
  end

  teardown { @dispatch&.drop! }

  test "ensure! creates the topic, both groups and the schedule once" do
    @dispatch.ensure!
    assert_includes @dispatch.topics, @dispatch.topic
    assert_equal @dispatch.groups.sort, @dispatch.consumer_groups.sort
    row = @dispatch.schedule_row
    assert_equal [ "* * * * *", @dispatch.beats, "true" ], row.values_at("cron", "target", "enabled").map(&:to_s)
  end

  test "a published message waits in every group until that group commits" do
    assert_nil @dispatch.publish!("order 1 shipped")
    assert_nil @dispatch.publish!(%q(it's here))
    a, b = @dispatch.groups
    assert_equal [ "order 1 shipped", "it's here" ], @dispatch.pending(a).map(&:text)
    # A read does not move the offset.
    assert_equal [ "order 1 shipped", "it's here" ], @dispatch.pending(a).map(&:text)

    first = @dispatch.pending(a).first
    assert_nil @dispatch.commit!(a, first.sequence)
    assert_equal [ "it's here" ], @dispatch.pending(a).map(&:text)
    assert_equal 2, @dispatch.pending(b).size, "a commit in one group leaves the other"
  end

  test "commit! takes only a pending sequence, never a client offset" do
    @dispatch.publish!("one")
    a = @dispatch.groups.first
    assert_equal "That message is not pending for #{a}.", @dispatch.commit!(a, "99")
    assert_equal "That message is not pending for #{a}.", @dispatch.commit!(a, "0:99999:999")
    assert_equal "Unknown consumer group.", @dispatch.commit!("nope", "1")
    assert_equal [ "one" ], @dispatch.pending(a).map(&:text)
  end

  test "commit! acks every message through the one it names" do
    %w[one two three].each { |text| @dispatch.publish!(text) }
    a = @dispatch.groups.first
    assert_nil @dispatch.commit!(a, @dispatch.pending(a)[1].sequence)
    assert_equal [ "three" ], @dispatch.pending(a).map(&:text)
  end

  test "ensure! creates a missing group again" do
    a, b = @dispatch.groups
    ActiveRecord::Base.connection.execute("DROP CONSUMER GROUP #{b} ON #{@dispatch.topic}")
    assert_equal [ a ], @dispatch.consumer_groups
    @dispatch.ensure!
    assert_equal @dispatch.groups.sort, @dispatch.consumer_groups.sort
  end

  test "a backslash and a semicolon publish as text" do
    assert_nil @dispatch.publish!(%q(a\'; b))
    assert_equal [ %q(a\'; b) ], @dispatch.pending(@dispatch.groups.first).map(&:text)
  end

  test "publish! refuses an empty or a long message" do
    assert_equal "Write a message.", @dispatch.publish!("  ")
    assert_equal "A message holds at most #{Dispatch::MAX_MESSAGE} characters.", @dispatch.publish!("x" * (Dispatch::MAX_MESSAGE + 1))
    assert_empty @dispatch.pending(@dispatch.groups.first)
  end

  test "a JSON-shaped message shows as its raw value" do
    @dispatch.publish!('{"a":1}')
    assert_equal [ '{"a":1}' ], @dispatch.pending(@dispatch.groups.first).map(&:text)
  end

  test "the schedule writes a heartbeat row with the time it ran" do
    assert_includes @dispatch.schedule_sql, "{ source: 'cron', ran_at: now() }"
    # A schedule fires once at creation, then each minute.
    beats = status = nil
    20.times do
      beats = @dispatch.heartbeats
      status = @dispatch.schedule_row["last_status"]
      break if beats.any? && status == "ok"
      sleep 0.25
    end
    assert_operator beats.size, :>=, 1
    assert_match(/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d/, beats.first["ran_at"].to_s)
    assert_equal "ok", status
    # The schedule can write another row between the two reads.
    assert_operator @dispatch.beat_count, :>=, beats.size
  end

  test "trim! removes heartbeats older than an hour with the server's clock" do
    assert_includes @dispatch.trim_sql, "now() - INTERVAL '1 hour'"
    conn = ActiveRecord::Base.connection
    old, fresh = [ 7200, 60 ].map { |ago| (Time.now.utc - ago).iso8601(6) }
    [ old, fresh ].each { |at| conn.execute("INSERT INTO #{@dispatch.beats} (source, ran_at) VALUES ('test', #{conn.quote(at)})") }
    @dispatch.trim!
    left = ActiveRecord::Base.uncached { conn.select_values("SELECT ran_at FROM #{@dispatch.beats}") }.map(&:to_s)
    assert_equal [ fresh ], left & [ old, fresh ]
  end

  test "drop! removes everything, runs again, and raises on a refused statement" do
    @dispatch.drop!
    assert_not_includes @dispatch.topics, @dispatch.topic
    # A new topic of the same name has none of the old groups.
    ActiveRecord::Base.connection.execute(@dispatch.topic_sql)
    assert_empty @dispatch.consumer_groups
    assert_nil @dispatch.schedule_row
    assert_not ActiveRecord::Base.connection.data_source_exists?(@dispatch.beats)
    # The first drop! removes that topic. The second finds nothing.
    assert_nothing_raised { 2.times { @dispatch.drop! } }
    assert_raises(ActiveRecord::StatementInvalid) { @dispatch.with(topic: "two words").drop! }
  end
end
