class KvSessionsController < ApplicationController
  layout "split"

  # Rails reads a format from the path extension, so a key ending in .json
  # asks for JSON. Every page here is HTML.
  before_action { request.format = :html }
  helper_method :key_path

  # Every render loads the list. The prefix filter takes a prefix that a key
  # holds. Anything else reads as All.
  before_action :load_list, only: %i[index show new]

  def index
    @counter   = KvSession.kv_get(KvSession::COUNTER_KEY).to_i
    @rate_user = params[:user].presence || "u42"
    @rate      = KvSession.rate_remaining(@rate_user)
  end

  # One key, read with kv_get. A key that is not set shows the missing pane.
  def show
    @key     = params[:key].to_s
    @get_sql = KvSession.kv_get_sql(@key)
    @value   = KvSession.kv_get(@key)
    render_missing KvSession, "key", back: kv_sessions_path(@filter), id: @key, sql: @get_sql if @value.nil?
    # On request: each read opens a connection, and HTTP creates an API key.
    @wire = WireRead.all(@key) if @value && params[:wire].present?
  end

  # The form takes its values from the query: a prefix, or a refused write.
  def new
    @entry = { key: (@prefix ? "#{@prefix}:" : ""), value: "", ttl: "" }.merge(params.permit(:key, :value, :ttl).to_h.symbolize_keys)
  end

  # The key is kept as typed: the overwrite form posts it back unchanged.
  def create
    key   = params[:key].to_s
    value = params[:value].to_s
    ttl   = params[:ttl].presence&.to_i
    error = if key.blank? then "Key required."
    elsif ttl && !ttl.positive? then "TTL must be a positive number of seconds."
    end
    return refuse(error) if error

    KvSession.kv_set(key, value, ttl: ttl)
    redirect_to key_path(key), notice: ttl ? "Saved #{key.truncate(80)}. It expires in #{ttl} seconds." : "Saved #{key.truncate(80)}."
  rescue ActiveRecord::StatementInvalid => e
    refuse "Save failed: #{e.message}"
  end

  # One atomic KV_INCR by +1, or by -1 when asked.
  def incr
    key   = params[:key].to_s
    value = KvSession.incr!(key, params[:by] == "-1" ? -1 : 1)
    redirect_to key_path(key), notice: "#{key.truncate(80)} is now #{value}."
  rescue ActiveRecord::StatementInvalid => e
    redirect_to key_path(key), alert: "Step failed: #{e.message}"
  end

  # One atomic KV_INCR: the page-view counter of the docs site.
  def hit
    views = KvSession.incr!(KvSession::COUNTER_KEY)
    redirect_to kv_sessions_path(about), notice: "Page view counted. Total: #{views}."
  end

  # One API call against the user's budget.
  def rate_check
    user   = params[:user].presence || "u42"
    result = KvSession.rate_check!(user)
    if result["allowed"]
      redirect_to kv_sessions_path(user: user, **about), notice: "Call allowed. #{result['remaining']} left in this window."
    else
      redirect_to kv_sessions_path(user: user, **about), alert: "Call blocked: #{result['message']}"
    end
  end

  # Calls in a row for the burst button.
  BURST = 10

  # BURST calls in a row: the budget lets the first ones through and refuses
  # the rest. The page draws the outcome from the burst param, 1 per allowed
  # call and 0 per refused one.
  def rate_burst
    user  = params[:user].presence || "u42"
    calls = Array.new(BURST) { KvSession.rate_check!(user)["allowed"] }
    redirect_to kv_sessions_path(user: user, burst: calls.map { |ok| ok ? 1 : 0 }.join, **about),
                notice: "#{calls.count(true)} of #{BURST} calls allowed."
  end

  def rate_reset
    user = params[:user].presence || "u42"
    KvSession.rate_reset!(user)
    redirect_to kv_sessions_path(user: user, **about), notice: "Budget reset for #{user}."
  end

  def destroy
    KvSession.kv_delete(params[:key])
    redirect_to kv_sessions_path, notice: "Deleted #{params[:key].to_s.truncate(80)}.", status: :see_other
  end

  private

  # A full scan: the list shows every key. The empty key has no URL, so the
  # list leaves it out.
  def load_list
    entries   = KvSession.order(:key).reject { |entry| entry.key.empty? }
    @total    = entries.size
    @prefixes = entries.filter_map { |entry| KvSession.prefix_of(entry.key) }.tally
    @prefix   = params[:prefix] if @prefixes.key?(params[:prefix])
    @filter   = { prefix: @prefix }.compact
    @entries  = @prefix ? entries.select { |entry| KvSession.prefix_of(entry.key) == @prefix } : entries
    @list     = paginate(@entries, path: kv_sessions_path(@filter))
    render_list_page
  end

  # Turbo loads a URL whose last part ends in a file extension natively: no
  # frame swap, no confirm, no toast. A trailing slash keeps a key such as
  # cfg.json inside Turbo, and Rails drops the slash before routing.
  def key_path(key, **params)
    kv_session_path(key: key, trailing_slash: true, **params)
  end

  # A refused write shows the form again with what was typed.
  def refuse(message)
    load_list
    @entry = { key: params[:key].to_s, value: params[:value].to_s, ttl: params[:ttl].to_s }
    flash.now[:alert] = message
    render :new, status: :unprocessable_entity
  end

  # A button in the use case pane returns to it.
  def about
    { pane: params[:pane].presence_in(%w[about]) }.compact
  end
end
