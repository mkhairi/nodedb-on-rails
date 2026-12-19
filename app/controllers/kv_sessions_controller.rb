class KvSessionsController < ApplicationController
  layout "split"

  # Rails reads a format from the path extension, so a key ending in .json
  # would ask for JSON. Every page here is HTML.
  before_action { request.format = :html }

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
    render_missing KvSession, "key", back: kv_sessions_path(@filter), sql: @get_sql if @value.nil?
  end

  # The form takes its values from the query: a prefix, or a refused write.
  def new
    @entry = { key: (@prefix ? "#{@prefix}:" : ""), value: "", ttl: "" }.merge(params.permit(:key, :value, :ttl).to_h.symbolize_keys)
  end

  def create
    key   = params[:key].to_s.strip
    value = params[:value].to_s
    ttl   = params[:ttl].presence&.to_i
    error = if key.blank? then "Key required."
    elsif ttl && !ttl.positive? then "TTL must be a positive number of seconds."
    end
    return redirect_to(new_kv_session_path(params.permit(:key, :value, :ttl)), alert: error) if error

    KvSession.kv_set(key, value, ttl: ttl)
    redirect_to kv_session_path(key: key), notice: ttl ? "Saved #{key}. It expires in #{ttl} seconds." : "Saved #{key}."
  end

  # One atomic KV_INCR by +1, or by -1 when asked.
  def incr
    key   = params[:key].to_s
    value = KvSession.incr!(key, params[:by] == "-1" ? -1 : 1)
    redirect_to kv_session_path(key: key), notice: "#{key} is now #{value}."
  rescue ActiveRecord::StatementInvalid => e
    redirect_to kv_session_path(key: key), alert: "Step failed: #{e.message}"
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

  def rate_reset
    user = params[:user].presence || "u42"
    KvSession.rate_reset!(user)
    redirect_to kv_sessions_path(user: user, **about), notice: "Budget reset for #{user}."
  end

  def destroy
    KvSession.kv_delete(params[:key])
    redirect_to kv_sessions_path, notice: "Deleted #{params[:key]}.", status: :see_other
  end

  private

  # A full scan: the list shows every key. The prefix is the text before the
  # first colon, and a key without one has none.
  def load_list
    entries   = KvSession.order(:key).to_a
    @prefixes = entries.filter_map { |entry| prefix_of(entry.key) }.tally
    @prefix   = params[:prefix] if @prefixes.key?(params[:prefix])
    @filter   = { prefix: @prefix }.compact
    @entries  = @prefix ? entries.select { |entry| prefix_of(entry.key) == @prefix } : entries
  end

  def prefix_of(key)
    key.include?(":") ? key.split(":", 2).first : nil
  end

  # A button in the use case pane returns to it.
  def about
    { pane: params[:pane].presence_in(%w[about]) }.compact
  end
end
