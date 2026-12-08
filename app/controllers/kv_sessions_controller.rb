class KvSessionsController < ApplicationController
  def index
    @entries = KvSession.order(:key).to_a
    @lookup_key   = params[:k].to_s
    @lookup_value = KvSession.kv_get(@lookup_key) if @lookup_key.present?

    @counter   = KvSession.kv_get(KvSession::COUNTER_KEY).to_i
    @rate_user = params[:user].presence || "u42"
    @rate      = KvSession.rate_remaining(@rate_user)
  end

  def create
    key   = params[:key].to_s.strip
    value = params[:value].to_s
    if key.blank?
      redirect_to(kv_sessions_path, alert: "Key required.") and return
    end
    ttl = params[:ttl].presence&.to_i
    if ttl && !ttl.positive?
      redirect_to(kv_sessions_path, alert: "TTL must be a positive number of seconds.") and return
    end
    KvSession.kv_set(key, value, ttl: ttl)
    redirect_to kv_sessions_path, notice: ttl ? "Saved #{key}. It expires in #{ttl} seconds." : "Saved #{key}."
  end

  # One atomic KV_INCR: the page-view counter of the docs site.
  def hit
    views = KvSession.incr!(KvSession::COUNTER_KEY)
    redirect_to kv_sessions_path, notice: "Page view counted. Total: #{views}."
  end

  # One API call against the user's budget.
  def rate_check
    user   = params[:user].presence || "u42"
    result = KvSession.rate_check!(user)
    if result["allowed"]
      redirect_to kv_sessions_path(user: user), notice: "Call allowed. #{result['remaining']} left in this window."
    else
      redirect_to kv_sessions_path(user: user), alert: "Call blocked: #{result['message']}"
    end
  end

  def rate_reset
    user = params[:user].presence || "u42"
    KvSession.rate_reset!(user)
    redirect_to kv_sessions_path(user: user), notice: "Budget reset for #{user}."
  end

  def destroy
    KvSession.kv_delete(params[:key])
    redirect_to kv_sessions_path, notice: "Deleted #{params[:key]}.", status: :see_other
  end

  def inspect_key
    @key   = params[:k].to_s
    @value = KvSession.kv_get(@key)
  end
end
