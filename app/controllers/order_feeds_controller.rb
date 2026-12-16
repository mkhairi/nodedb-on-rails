class OrderFeedsController < ApplicationController
  ORDERS   = 12
  UPCOMING = 5
  STEPS    = %w[process crash replay].freeze

  def show
    load_feed
  rescue => e
    @error = explain(e)
  end

  # The page polls this partial every 2 s.
  def live
    load_feed
    render partial: "live"
  rescue => e
    render plain: explain(e), status: :service_unavailable
  end

  def create
    redirect_to order_feed_path, notice: "Placed order #{FeedOrder.place!(1).first}."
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
    if FeedOrder.advance!(id, status)
      redirect_to order_feed_path, notice: "#{id} is now #{status}."
    else
      before = FeedOrder::STATUSES[FeedOrder::STATUSES.index(status) - 1]
      redirect_to order_feed_path, alert: "#{id} is not #{before}, so it cannot move to #{status}."
    end
  rescue => e
    redirect_to order_feed_path, alert: explain(e)
  end

  def station
    station = FeedStation.new(params[:station].to_s)
    case params[:step].to_s
    when "process"
      count = station.process!
      redirect_to order_feed_path, notice: count.zero? ? "Nothing waits for #{station.name}." : "#{station.name} handled #{helpers.pluralize(count, 'event')}."
    when "crash"
      count = station.process!(commit: false)
      return redirect_to(order_feed_path, notice: "Nothing waits for #{station.name}.") if count.zero?

      redirect_to order_feed_path, alert: "#{station.name} saved #{helpers.pluralize(count, 'receipt')} and crashed before the commit. Process 10 gets the same events again."
    when "replay"
      station.replay!
      redirect_to order_feed_path, notice: "#{station.name} starts again from the oldest event."
    else
      redirect_to order_feed_path, alert: "Step must be one of #{STEPS.join(', ')}."
    end
  rescue => e
    redirect_to order_feed_path, alert: explain(e)
  end

  private

  def load_feed
    @orders   = FeedOrder.order(placed_at: :desc).limit(ORDERS).to_a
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
    when /could not serialize|40001/
      "Another request changed the same row. Try again."
    when /(change stream|consumer group) '.*' does not exist/
      "#{error.message} Run bin/rails runner db/seeds.rb to create it."
    else
      error.message
    end
  end
end
