# The spatial heat map. The map and the list show the pickups binned into
# H3 cells. An area, drawn on the map or picked from the presets, comes as
# ?area=lng lat,lng lat,... and runs ST_Within over the spatial index.
class PickupsController < ApplicationController
  layout "split"

  def index
    res = params[:res].to_s.to_i # to_s: ?res[]=8 sends an array
    @res = Pickup::RESOLUTIONS.include?(res) ? res : Pickup::DEFAULT_RESOLUTION
    @area = params[:area].presence if params[:area].is_a?(String)
    @heat = Pickup.heat(@res)
    @heat_sql = Pickup.heat_sql(@res)
    search_area if @area
  end

  private

  def search_area
    @ring = Pickup.parse_area(@area)
    @within_sql = Pickup.within_sql(@ring)
    @found = Pickup.search(@ring)
    @plan = Pickup.plan(@ring)
  rescue ArgumentError => e
    @area_error = e.message
  rescue ActiveRecord::StatementInvalid => e
    @area_error = Pickup.server_error(e)
  end
end
