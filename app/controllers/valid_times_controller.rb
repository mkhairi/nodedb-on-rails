# Valid-time demo. rate_plans is bitemporal; each plan has an effective
# date on the valid-time axis. The page reads the plans in effect at a
# chosen real-world date (AS OF VALID TIME), optionally as the catalog
# was recorded at a chosen system time (AS OF SYSTEM TIME), and shows the
# version table carrying both axes.
class ValidTimesController < ApplicationController
  layout "split"

  before_action :ensure_demo
  before_action :load_state

  def index; end

  private

  def ensure_demo
    ValidTimeDemo.ensure!
  rescue StandardError => e
    Rails.logger.warn("ValidTimesController#ensure_demo: #{e.class}: #{e.message.strip}")
  end

  def load_state
    @valid_date  = parse_date(params[:valid]) || Date.current
    # The last instant of the chosen UTC day, so a plan effective anytime
    # that day counts, whatever time of day it was seeded.
    @valid_ms    = ((@valid_date + 1).to_time(:utc).to_i * 1000) - 1
    @system_ms   = params[:system].to_s[/\A\d{1,13}\z/]&.to_i
    @filter      = { valid: @valid_date.iso8601, system: @system_ms }.compact
    @plans             = paginate(ValidTimeDemo.plans_as_of(@valid_ms, @system_ms), path: valid_time_path(@filter))
    return render_list_page if @list_page

    @versions          = ValidTimeDemo.versions
    @before_correction = ValidTimeDemo.before_correction_ms
    @list_sql          = ValidTimeDemo.plans_sql(@valid_ms, @system_ms)
  end

  def parse_date(str)
    Date.iso8601(str.to_s)
  rescue ArgumentError
    nil
  end
end
