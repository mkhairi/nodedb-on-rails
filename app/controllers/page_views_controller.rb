class PageViewsController < ApplicationController
  # The country filter takes a known country only. Anything else reads as All.
  def index
    @country    = params[:country] if PageView::COUNTRIES.include?(params[:country])
    @path_sql   = PageView.path_stats_sql(country: @country)
    @total      = PageView.count
    @by_country = PageView.by_country_device
    @path_stats = PageView.path_stats(country: @country)
    @slow_views = PageView.slow_count
  rescue => e
    @error      = e.message
    @total      ||= 0
    @by_country ||= []
    @path_stats ||= []
    @slow_views ||= 0
  end

  # The columnar engine needs `id` in every INSERT, so the id is set here.
  def create
    PageView.create!(view_params.merge(id: SecureRandom.uuid))
    redirect_to page_views_path, notice: "Page view recorded."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to page_views_path, alert: "Failed: #{e.record.errors.full_messages.to_sentence}"
  rescue => e
    redirect_to page_views_path, alert: "Insert failed: #{e.message}"
  end

  private

  def view_params
    params.expect(page_view: %i[path country device latency_ms bytes])
  end
end
