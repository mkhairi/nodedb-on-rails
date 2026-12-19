class PageViewsController < ApplicationController
  layout "split"

  # The country filter takes a known country only. Anything else reads as All.
  # Every render loads the list, the paths under that filter.
  before_action :set_country
  before_action :load_list, except: :create

  def index
    @by_country = PageView.by_country_device
    @slow_views = PageView.slow_count
    @histogram  = PageView.latency_histogram(country: @country)
    @p50, @p95  = [ 0.5, 0.95 ].map { |fraction| PageView.percentile(fraction, country: @country) }
  end

  # One path. The glob id is the path without its leading slash. A path with
  # no views from the chosen country shows an empty pane, not the missing one.
  def show
    @page          = "/#{params[:id]}"
    @breakdown_sql = PageView.path_breakdown_sql(path: @page, country: @country)
    @breakdown     = PageView.path_breakdown(path: @page, country: @country)
    return if @breakdown.any? || (@country && PageView.where(path: @page).limit(1).pluck(:id).any?)

    render_missing PageView, "path", back: page_views_path(@filter), sql: @breakdown_sql
  end

  def new
    @page_view = PageView.new(path: "/pricing", country: @country || "MY", device: "desktop", latency_ms: 120, bytes: 48_000)
  end

  # The columnar engine needs `id` in every INSERT, so the id is set here.
  def create
    @page_view = PageView.new(view_params.merge(id: SecureRandom.uuid))
    if @page_view.save
      redirect_to helpers.page_pane_path(@page_view.path), notice: "Page view recorded."
    else
      refuse
    end
  rescue ActiveRecord::StatementInvalid => e
    @page_view.errors.add(:base, "Insert failed: #{e.message}")
    refuse
  end

  private

  def set_country
    @country = params[:country] if PageView::COUNTRIES.include?(params[:country])
    @filter  = { country: @country }.compact
  end

  def load_list
    @path_sql   = PageView.path_stats_sql(country: @country)
    @path_stats = PageView.path_stats(country: @country)
  end

  def refuse
    load_list
    render :new, status: :unprocessable_entity
  end

  def view_params
    params.expect(page_view: %i[path country device latency_ms bytes])
  end
end
