class OrderFeedsController < ApplicationController
  layout "split"

  ORDERS   = 30
  UPCOMING = 5
  STEPS    = %w[process crash replay].freeze

  before_action :load_list, only: %i[show order]

  # The use case pane: the three stations.
  def show
    load_stations
  rescue => e
    @error = explain(e)
  end

  # One order and what each station did with its events.
  def order
    @current = params[:id].to_s
    @sql     = FeedReceipt.where(order_id: @current).order(:handled_at).to_sql
    @order   = FeedOrder.find_by(id: @current)
    return render_missing(FeedOrder, "order", back: order_feed_path(@filter)) unless @order

    receipts  = FeedReceipt.where(order_id: @order.id).order(:handled_at).to_a
    @receipts = receipts.size
    @stations = FeedStation.all.map do |station|
      { name: station.name, receipts: receipts.select { |receipt| receipt.station == station.name },
        waiting: station.queue(FeedStation::QUEUE_MAX).count { |event| event["row_id"] == @order.id } }
    end
  rescue => e
    @error = explain(e)
  end

  # The list polls this every 2 s: a morph update for the rows, and one for
  # the stations unless an order is open. path is the page the poll runs on,
  # so the open order keeps its mark.
  def live
    @current = params[:path].to_s[%r{\A/order_feed/orders/([^/]+)\z}, 1]
    load_list
    load_stations unless @current
    render partial: "live"
  rescue => e
    render plain: explain(e), status: :service_unavailable
  end

  def create
    id = FeedOrder.place!(1).first
    redirect_to order_feed_order_path(id), notice: "Placed order #{id}."
  rescue => e
    redirect_to order_feed_path, alert: "Order failed: #{explain(e)}"
  end

  def rush
    redirect_to order_feed_path, notice: "Placed #{FeedOrder.place!(50).size} orders."
  rescue => e
    redirect_to order_feed_path, alert: "Rush hour failed: #{explain(e)}"
  end

  def advance
    id, status = params[:id].to_s, params[:status].to_s
    # The id goes into the flash cookie, which holds 4 KB.
    unless id.match?(/\Ao-\h{8}\z/)
      return redirect_to(order_feed_path, alert: "An order id looks like o-7f3a11bc.")
    end

    if FeedOrder.advance!(id, status)
      redirect_to order_feed_order_path(id), notice: "#{id} is now #{status}."
    else
      before = FeedOrder::STATUSES[FeedOrder::STATUSES.index(status) - 1]
      redirect_to order_feed_order_path(id), alert: "#{id} is not #{before}, or it does not exist, so it cannot move to #{status}."
    end
  rescue => e
    redirect_to order_feed_path, alert: explain(e)
  end

  # The station buttons sit in the use case pane, so a step returns to it.
  def station
    back    = order_feed_path(pane: params[:pane].presence_in(%w[about]))
    station = FeedStation.new(params[:station].to_s)
    case params[:step].to_s
    when "process"
      count = station.process!
      redirect_to back, notice: count.zero? ? "Nothing waits for #{station.name}." : "#{station.name} handled #{helpers.pluralize(count, 'event')}."
    when "crash"
      count = station.process!(commit: false)
      return redirect_to(back, notice: "Nothing waits for #{station.name}.") if count.zero?

      redirect_to back, alert: "#{station.name} saved #{helpers.pluralize(count, 'receipt')} and crashed before the commit. Process 10 gets the same events again."
    when "replay"
      station.replay!
      redirect_to back, notice: "#{station.name} starts again from the oldest event."
    else
      redirect_to back, alert: "Step must be one of #{STEPS.join(', ')}."
    end
  rescue => e
    redirect_to back, alert: explain(e)
  end

  private

  # The newest orders. The status filter takes a status, anything else reads
  # as All.
  def load_list
    @status   = params[:status].presence_in(FeedOrder::STATUSES)
    @filter   = { status: @status }.compact
    scope     = FeedOrder.order(placed_at: :desc).limit(ORDERS)
    scope     = scope.where(status: @status) if @status
    @list_sql = scope.to_sql
    @orders   = scope.to_a
  end

  def load_stations
    handled   = FeedReceipt.group(:station).count
    @stations = FeedStation.all.map do |station|
      { name: station.name, queue: station.queue, handled: handled[station.name].to_i,
        receipts: FeedReceipt.where(station: station.name).order(handled_at: :desc).limit(UPCOMING).to_a }
    end
  end

  def explain(error)
    case error.message
    when /offset regression/
      "Another worker was faster and committed a later position. Every receipt is saved."
    when /could not serialize/
      "Another request changed the same row. Try again."
    when /(change stream|consumer group) '.*' does not exist/
      "#{error.message.strip}. Run bin/rails runner 'FeedStation.ensure!' to create it."
    else
      error.message
    end
  end
end
