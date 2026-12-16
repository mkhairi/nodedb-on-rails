# One consumer group on the change stream of feed_orders. Each station has its
# own position in the stream, so each one receives every event.
#
# Delivery is at least once: a station saves its receipts first and commits its
# position after. A crash between the two sends the same events again.
class FeedStation
  NAMES     = %w[kitchen courier billing].freeze
  BATCH     = 10
  QUEUE_MAX = 50

  class_attribute :stream, default: "feed_events"

  attr_reader :name

  class << self
    def all = NAMES.map { |name| new(name) }

    # Creates the stream and the groups that are missing. The schema dump holds
    # neither, so the migration and the seeds both call this.
    def ensure!
      create("CHANGE STREAM #{stream} ON #{FeedOrder.table_name}")
      NAMES.each { |name| create("CONSUMER GROUP #{name} ON #{stream}") }
    end

    # Drops the groups too. The server refuses to drop a collection that has a
    # stream, so this goes first.
    def drop! = connection.execute("DROP CHANGE STREAM IF EXISTS #{stream}")

    def connection = ActiveRecord::Base.connection

    private

    def create(object)
      connection.execute("CREATE #{object}")
    rescue ActiveRecord::StatementInvalid => e
      raise unless e.message.include?("already exists")
    end
  end

  def initialize(name)
    raise ArgumentError, "Station must be one of #{NAMES.join(', ')}." unless NAMES.include?(name)

    @name = name
  end

  # A read never moves the position, so the page uses it to show the queue.
  def queue_sql(limit) = "SELECT * FROM STREAM #{stream} CONSUMER GROUP #{name} LIMIT #{Integer(limit)}"

  def queue(limit = QUEUE_MAX + 1)
    connection.uncached { connection.select_all(queue_sql(limit)).to_a }
  end

  # Acknowledges the event and every earlier one. Events of one collection
  # share one partition, so the last event of a batch covers the batch.
  # COMMIT OFFSETS without a position skips unread events, so never use it here.
  def commit_sql(event)
    "COMMIT OFFSET PARTITION #{Integer(event['partition'])} AT #{event['offset']} ON #{stream} CONSUMER GROUP #{name}"
  end

  def commit!(event) = connection.execute(commit_sql(event))

  # Handles the next batch and returns its size. commit: false is the crash.
  # The receipts and the commit are two statements, never one transaction.
  def process!(commit: true)
    events = queue(BATCH)
    return 0 if events.empty?

    FeedReceipt.save_batch!(name, events)
    commit!(events.last) if commit
    events.size
  end

  # A new group starts at the oldest event that the stream retains. An earlier
  # replay that stopped halfway leaves no group, so a missing one is fine.
  def replay!
    begin
      connection.execute("DROP CONSUMER GROUP #{name} ON #{stream}")
    rescue ActiveRecord::StatementInvalid => e
      raise unless e.message.include?("does not exist")
    end
    self.class.ensure!
  end

  private

  def connection = self.class.connection
end
