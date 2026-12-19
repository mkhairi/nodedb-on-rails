require "test_helper"

# Live order feed page. Each test swaps in its own collections and stream, so
# the demo orders and the positions of its consumer groups stay untouched.
class OrderFeedsControllerTest < ActionDispatch::IntegrationTest
  setup do
    skip_if_daemon_down!
    @saved = [ FeedOrder.table_name, FeedReceipt.table_name, FeedStation.stream ]
    tag    = SecureRandom.hex(4)
    FeedOrder.table_name   = "test_feed_orders_#{tag}"
    FeedReceipt.table_name = "test_feed_receipts_#{tag}"
    FeedStation.stream     = "test_feed_events_#{tag}"
    conn.create_document_strict(FeedOrder.table_name.to_sym) do |t|
      t.column :id,        "TEXT PRIMARY KEY"
      t.column :customer,  :text
      t.column :total,     :decimal
      t.column :status,    :text
      t.column :placed_at, :datetime
    end
    conn.create_document_strict(FeedReceipt.table_name.to_sym) do |t|
      t.column :id,         "TEXT PRIMARY KEY"
      t.column :station,    :text
      t.column :order_id,   :text
      t.column :event_type, :text
      t.column :deliveries, :integer
      t.column :handled_at, :datetime
    end
    FeedStation.ensure!
  end

  teardown do
    next unless @saved

    FeedStation.drop! rescue nil
    [ FeedOrder, FeedReceipt ].each { |model| conn.execute("DROP COLLECTION #{model.table_name} PURGE") rescue nil }
    FeedOrder.table_name, FeedReceipt.table_name, FeedStation.stream = @saved
  end

  def conn = ActiveRecord::Base.connection

  def kitchen = FeedStation.new("kitchen")

  def link(path) = "a[data-turbo-frame=detail][href^='#{path}']"

  def receipts(station = "kitchen") = FeedReceipt.where(station: station).to_a

  # An event reaches the stream a few milliseconds after its write.
  def wait_for_events(count, station = kitchen)
    deadline = 5.seconds.from_now
    sleep 0.01 until station.queue(200).size >= count || Time.current > deadline
    assert_equal count, station.queue(200).size
  end

  def place!(count)
    FeedOrder.place!(count).tap { wait_for_events(count) }
  end

  def station!(step, station: "kitchen")
    post station_order_feed_path, params: { station: station, step: step }
    assert_redirected_to order_feed_path
    follow_redirect!
  end

  test "GET /order_feed shows the orders beside the use case and the three stations" do
    id = place!(1).first
    get order_feed_path
    assert_split detail: /Use case/
    assert_select "#use-case pre code", count: 4
    assert_includes response.body, CGI.escapeHTML(kitchen.queue_sql(FeedStation::BATCH))
    assert_select "#list-pane #orders #{link(order_feed_order_path(id))}", text: /placed/
    assert_select "#list-pane [data-controller=feed][data-feed-url-value='#{live_order_feed_path}'] #feed-status"
    FeedStation::NAMES.each { |name| assert_select "#stations #station-#{name} [data-waiting]", text: "1" }
    assert_select "#stations form[data-turbo-frame=_top]", count: 9
    assert_select "#sidebar a[aria-current=page]", count: 1, text: /Order feed/
    [ [ "Place an order", order_feed_path ], [ "Rush hour: 50 orders", rush_order_feed_path ] ].each do |name, path|
      assert_select "header:has(button[aria-controls=sidebar]) form[action=?] button[title='#{name}']", path, text: name
    end
    refute_select ".alert"
  end

  test "GET live sends the rows and the stations as two morph updates" do
    id = place!(1).first
    get live_order_feed_path
    assert_response :success
    refute_includes response.body, "<html"
    assert_select "turbo-stream[action=update][method=morph]", count: 2
    assert_select "turbo-stream[target=orders] #{link(order_feed_order_path(id))}"
    assert_select "turbo-stream[target=orders] a[aria-current]", count: 0
    assert_select "turbo-stream[target=stations] #station-courier [data-waiting]", text: "1"

    get live_order_feed_path(path: order_feed_order_path(id))
    assert_select "turbo-stream[target=orders] #{link(order_feed_order_path(id))}[aria-current=page]", 1
  end

  test "the status filter narrows the rows with query-only links and the poll keeps it" do
    placed, cooking = place!(2)
    FeedOrder.advance!(cooking, "cooking")
    get order_feed_path(status: "cooking")
    assert_select "#status-filter a[aria-current=page]", text: "cooking"
    assert_select "#status-filter a[href='?']", text: "All"
    assert_select "#status-filter a[href='?status=placed']", text: "placed"
    assert_select "#{row(order_feed_order_path(cooking))}[href$='status=cooking']", 1
    assert_select row(order_feed_order_path(placed)), 0
    assert_select "[data-feed-url-value='#{live_order_feed_path(status: "cooking")}']"
  end

  test "an order opens in the pane with its path through the three stations" do
    id = place!(1).first
    station!("process")
    get order_feed_order_path(id)
    assert_split detail: /#{id}/
    assert_select "#{row(order_feed_order_path(id))}[aria-current=page]", 1
    assert_select "#detail [data-open]"
    assert_select "#steps [aria-current=step]", text: /placed/
    assert_select "#at-kitchen [data-deliveries]", text: "1x"
    assert_select "#at-kitchen", text: /Handled/
    %w[courier billing].each { |name| assert_select "#at-#{name}", text: /Waiting/ }
    assert_select "#detail form[data-turbo-frame=_top] input[name=status][value=cooking]"
    assert_select "#detail .query-line code", text: FeedReceipt.where(order_id: id).order(:handled_at).to_sql
  end

  test "an order that does not exist shows the missing pane" do
    get order_feed_order_path("o-00000000")
    assert_response :not_found
    assert_split detail: /No order has this id/
    assert_select "#detail p code", text: "o-00000000"
  end

  test "a new order and a status change open the order, a station step keeps the use case" do
    post order_feed_path
    id = flash[:notice].to_s[/o-\h{8}/]
    assert_redirected_to order_feed_order_path(id)
    patch advance_order_feed_path, params: { id: id, status: "cooking" }
    assert_redirected_to order_feed_order_path(id)
    post station_order_feed_path, params: { station: "kitchen", step: "process", pane: "about" }
    assert_redirected_to order_feed_path(pane: "about")
  end

  test "POST places one order and rush hour places fifty, each with one event" do
    post order_feed_path
    follow_redirect!
    assert_match(/\APlaced order o-\h{8}\.\z/, flash[:notice].to_s)
    wait_for_events(1)
    post rush_order_feed_path
    follow_redirect!
    assert_equal "Placed 50 orders.", flash[:notice]

    wait_for_events(51)
    assert_equal 51, FeedOrder.count
    assert_equal FeedOrder.pluck(:id).sort, kitchen.queue(100).map { |event| event["row_id"] }.sort
    get live_order_feed_path
    assert_select "#station-kitchen [data-waiting]", text: "50+"
  end

  test "PATCH moves an order one step and refuses any other step" do
    id = place!(1).first
    patch advance_order_feed_path, params: { id: id, status: "cooking" }
    follow_redirect!
    assert_equal "#{id} is now cooking.", flash[:notice]
    assert_equal "cooking", FeedOrder.find(id).status
    wait_for_events(2)
    assert_equal %w[INSERT UPDATE], kitchen.queue(10).map { |event| event["event_type"] }

    # A stale button repeats the step, the second one skips a step.
    [ [ "cooking", /#{id} is not placed/ ], [ "delivered", /#{id} is not ready/ ],
     [ "placed", /Status must be one of cooking, ready, delivered/ ], [ "x", /Status must be one of/ ] ].each do |status, pattern|
      patch advance_order_feed_path, params: { id: id, status: status }
      follow_redirect!
      assert_match pattern, flash[:alert].to_s
    end
    assert_equal "cooking", FeedOrder.find(id).status
    assert_equal 2, kitchen.queue(10).size
  end

  test "an order id that the app never makes is refused before any write" do
    [ "", "x" * 4_000, [ "o-00000000" ], { a: "o-00000000" } ].each do |id|
      patch advance_order_feed_path, params: { id: id, status: "cooking" }
      assert_redirected_to order_feed_path
      follow_redirect!
      assert_equal "An order id looks like o-7f3a11bc.", flash[:alert]
    end
    patch advance_order_feed_path, params: { id: "o-00000000", status: "cooking" }
    follow_redirect!
    assert_equal "o-00000000 is not placed, or it does not exist, so it cannot move to cooking.", flash[:alert]
    assert_empty kitchen.queue
  end

  test "process saves one receipt per event and moves only its own station" do
    ids = place!(12)
    order = kitchen.queue.map { |event| event["row_id"] }
    assert_equal ids.sort, order.sort
    station!("process")
    assert_equal "kitchen handled 10 events.", flash[:notice]
    assert_equal order.first(10), receipts.sort_by(&:handled_at).map(&:order_id)
    assert_equal [ 1 ], receipts.map(&:deliveries).uniq
    assert_equal order.last(2), kitchen.queue.map { |event| event["row_id"] }
    assert_equal 12, FeedStation.new("courier").queue.size

    station!("process")
    assert_equal "kitchen handled 2 events.", flash[:notice]
    station!("process")
    assert_equal "Nothing waits for kitchen.", flash[:notice]
    assert_equal 12, receipts.size
  end

  test "a crash on an empty queue saves nothing" do
    station!("crash")
    assert_equal "Nothing waits for kitchen.", flash[:notice]
    assert_equal 0, FeedReceipt.count
  end

  test "a crash before the commit redelivers the same events onto the same receipts" do
    ids = place!(3)
    station!("crash")
    assert_match(/kitchen saved 3 receipts and crashed before the commit/, flash[:alert].to_s)
    assert_equal 3, kitchen.queue.size

    station!("process")
    assert_empty kitchen.queue
    assert_equal ids.sort, receipts.map(&:order_id).sort
    assert_equal [ 2 ], receipts.map(&:deliveries).uniq
    assert_select "#station-kitchen [data-deliveries]", text: "2x", count: 3
  end

  test "replay gives the station every retained event again" do
    place!(3)
    station!("process")
    assert_empty kitchen.queue
    station!("replay")
    assert_equal "kitchen starts again from the oldest event.", flash[:notice]
    wait_for_events(3)
    assert_equal 3, FeedStation.new("billing").queue.size
    station!("process")
    assert_equal [ 2 ], receipts.map(&:deliveries).uniq
  end

  test "a wrong station or step runs nothing" do
    place!(1)
    station!("process", station: "kitchen; DROP")
    assert_match(/Station must be one of kitchen, courier, billing/, flash[:alert].to_s)
    station!("destroy")
    assert_match(/Step must be one of process, crash, replay/, flash[:alert].to_s)
    assert_equal 0, FeedReceipt.count
    assert_equal 1, kitchen.queue.size
  end

  test "a late commit reports that another worker was faster" do
    place!(2)
    events = kitchen.queue
    kitchen.commit!(events.last)
    error = assert_raises(ActiveRecord::StatementInvalid) { kitchen.commit!(events.first) }
    assert_match(/offset regression/, error.message)
    assert_match(/Another worker was faster/, OrderFeedsController.new.send(:explain, error))
  end

  test "replay creates a group that is missing" do
    place!(2)
    conn.execute("DROP CONSUMER GROUP kitchen ON #{FeedStation.stream}")
    station!("replay")
    assert_equal "kitchen starts again from the oldest event.", flash[:notice]
    wait_for_events(2)
  end

  test "a missing group names itself and the command that creates it" do
    conn.execute("DROP CONSUMER GROUP billing ON #{FeedStation.stream}")
    get order_feed_path
    assert_response :success
    assert_select ".alert", text: /consumer group 'billing' does not exist on stream '\w+'\. Run bin\/rails runner 'FeedStation\.ensure!'/
    get live_order_feed_path
    assert_response :service_unavailable
    assert_match(/consumer group 'billing' does not exist/, response.body)

    FeedStation.ensure!
    get order_feed_path
    refute_select ".alert"
  end
end
