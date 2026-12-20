# A durable topic with two consumer groups, and a cron schedule that
# writes a heartbeat row each minute. Each group keeps its own committed
# offset: a message stays pending in a group until that group commits it.
#
# Not an AR model: topics and schedules are NodeDB DDL that AR does not
# express, and db/schema.rb does not dump them. ensure! creates what is
# missing. NodeDB has no IF NOT EXISTS for either, so ensure! checks SHOW
# TOPICS, SHOW CONSUMER GROUPS and SHOW SCHEDULES first.
class Dispatch < Data.define(:topic, :groups, :schedule, :beats)
  MAX_MESSAGE = 200
  PENDING_LIMIT = 50
  HEARTBEAT_LIMIT = 10
  KEEP_BEATS = 3600 # seconds

  Message = Data.define(:sequence, :partition, :offset, :text, :at)

  def self.demo = @demo ||= new(topic: "dispatch_events", groups: %w[billing audit], schedule: "heartbeat", beats: "heartbeats")

  def topic_sql = "CREATE TOPIC #{topic} WITH (RETENTION = '1 hour')"

  # The documented body INSERT INTO x { ran_at: now() } fails at run time
  # with "unknown bare word: 'now'". The VALUES form runs.
  def schedule_sql
    <<~SQL.strip
      CREATE SCHEDULE #{schedule} CRON '* * * * *' AS BEGIN
        INSERT INTO #{beats} (source, ran_at) VALUES ('cron', now());
      END
    SQL
  end

  def read_sql(group) = "SELECT * FROM TOPIC #{topic} CONSUMER GROUP #{group} LIMIT #{PENDING_LIMIT}"
  def heartbeats_sql = "SELECT id, source, ran_at FROM #{beats} ORDER BY ran_at DESC LIMIT #{HEARTBEAT_LIMIT}"

  def ensure!
    conn.execute(topic_sql) unless topics.include?(topic)
    (groups - consumer_groups).each { |group| conn.execute("CREATE CONSUMER GROUP #{group} ON #{topic}") }
    conn.execute(schedule_sql) unless schedule_row
  end

  # For tests and the smoke run: drops the schedule, the groups, the topic
  # and the heartbeat collection.
  def drop!
    [ "DROP SCHEDULE #{schedule}", *groups.map { |group| "DROP CONSUMER GROUP #{group} ON #{topic}" },
      "DROP TOPIC #{topic}", "DROP COLLECTION #{beats}" ].each do |sql|
      conn.execute(sql)
    rescue ActiveRecord::StatementInvalid
      nil
    end
  end

  def topics = read("SHOW TOPICS").map { |row| row["name"] }
  def consumer_groups = read("SHOW CONSUMER GROUPS ON #{topic}").map { |row| row["group_name"] }
  def schedule_row = read("SHOW SCHEDULES").find { |row| row["name"] == schedule }
  def heartbeats = read(heartbeats_sql)
  def beat_count = read("SELECT COUNT(*) AS n FROM #{beats}").first&.fetch("n").to_i

  # Returns nil, or the error to show.
  def publish!(text)
    text = text.to_s.delete("\0").strip
    return "Write a message." if text.empty?
    return "A message holds at most #{MAX_MESSAGE} characters." if text.size > MAX_MESSAGE

    conn.execute("PUBLISH TO #{topic} #{conn.quote(text)}")
    nil
  rescue ActiveRecord::StatementInvalid => e
    server_error(e)
  end

  # The messages after the group's committed offset. A read does not move
  # the offset.
  def pending(group)
    raise ArgumentError, "unknown consumer group #{group}" unless groups.include?(group)

    read(read_sql(group)).map { |row| message(row) }
  end

  # Commits the group through one pending message. The form sends only the
  # sequence. The offset comes from the server's own row: on 1cc7e23d5 NodeDB
  # accepts an offset past the tail, and the group then skips every later
  # message.
  # Plain COMMIT OFFSETS acks the group's last read, which a second tab
  # moves. Returns nil, or the error to show.
  def commit!(group, sequence)
    return "Unknown consumer group." unless groups.include?(group)

    wanted = Integer(sequence.to_s, 10, exception: false)
    message = pending(group).find { |m| m.sequence == wanted }
    return "That message is not pending for #{group}." unless message

    conn.execute("COMMIT OFFSET PARTITION #{message.partition} AT #{message.offset} ON #{topic} CONSUMER GROUP #{group}")
    nil
  rescue ActiveRecord::StatementInvalid => e
    server_error(e)
  end

  # Removes heartbeats older than an hour. The cutoff is a literal from
  # Ruby: in NodeDB, now() - INTERVAL '1 minute' returns NULL.
  def trim!
    cutoff = (Time.now.utc - KEEP_BEATS).iso8601(6)
    conn.execute("DELETE FROM #{beats} WHERE ran_at < #{conn.quote(cutoff)}")
  end

  private

  def conn = ActiveRecord::Base.connection

  # Uncached: a read, a commit and a read again repeat one statement in a
  # request.
  def read(sql) = ActiveRecord::Base.uncached { conn.select_all(sql).to_a }

  # PUBLISH stores text as {"message": text}, and JSON-shaped text as the
  # value itself. The page shows the text, or the raw value.
  def message(row)
    value = row["new_value"].to_s
    parsed = JSON.parse(value) rescue nil
    text = parsed.is_a?(Hash) && parsed.key?("message") ? parsed["message"].to_s : value
    Message.new(sequence: Integer(row["sequence"]), partition: Integer(row["partition"]), offset: row["offset"],
                text: text, at: Time.at(Integer(row["event_time"]) / 1000.0).utc)
  end

  # The server's message, without the adapter's prefix (pgwire leads with
  # "ERROR:", native with the SQLSTATE).
  def server_error(error)
    (error.cause || error).message.lines.first.to_s.strip.sub(/\A(?:ERROR:\s*|[0-9A-Z]{5}:\s*)/, "")
  end
end
