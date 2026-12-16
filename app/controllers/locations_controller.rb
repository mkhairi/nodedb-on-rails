class LocationsController < ApplicationController
  Hit = Data.define(:id, :name, :lat, :lon, :distance_m)

  layout "split", except: :near

  # The split pages show the list beside the detail pane.
  before_action :load_list, except: %i[map near]
  before_action :set_location, only: %i[show destroy]

  # A user in Jakarta by default: which edge sites are closest?
  def index
    @lat         = latitude(-6.2088)
    @lon         = longitude(106.8456)
    @limit       = (params[:limit].presence || 3).to_i.clamp(1, 10)
    @nearest_sql = Location.nearest_sql(lat: @lat, lon: @lon, limit: @limit)
    @nearest     = Location.distance_rows(@nearest_sql)
  end

  # The site itself is its own closest site, so ask for one row more.
  def show
    @nearest_sql = Location.nearest_sql(lat: @location.lat, lon: @location.lon, limit: 4)
    @nearest     = Location.distance_rows(@nearest_sql)
  end

  def new
    @location = Location.new(lat: 40.7128, lon: -74.0060)
  end

  def create
    @location = Location.new(location_params)
    if @location.save
      redirect_to location_path(@location), notice: "Location pinned."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def destroy
    @location.destroy
    redirect_to locations_path, notice: "Location removed.", status: :see_other
  end

  # Legacy /locations/map route — combined into the index. Redirect.
  def map
    redirect_to locations_path, status: :moved_permanently
  end

  # `locations` stores plain lat/lon floats, not a geometry column, so
  # the radius filter measures ST_Distance from ST_Point(lon, lat).
  def near
    @lat    = latitude(40.7128)
    @lon    = longitude(-74.0060)
    # Half the equator covers every point; the cap also stops Infinity.
    @meters = (params[:meters].presence || 5_000_000).to_f.clamp(0.0, 40_000_000.0)
    @within_sql = Location.within_sql(lat: @lat, lon: @lon, meters: @meters)
    @hits = Location.distance_rows(@within_sql).map do |row|
      Hit.new(id: row["id"], name: row["name"], lat: row["lat"], lon: row["lon"], distance_m: row["dist_m"])
    end
    respond_to do |format|
      format.html
      format.json { render json: { lat: @lat, lon: @lon, meters: @meters, hits: @hits.map(&:to_h) } }
    end
  rescue => e
    raise unless request.format.json?

    render json: { error: e.message }, status: :service_unavailable
  end

  private

  def load_list
    @list      = Location.order(:name)
    @locations = @list.to_a
  end

  def set_location
    @location = Location.find_by(id: params[:id].to_s)
    render_missing "site", back: locations_path, sql: Location.where(id: params[:id].to_s).limit(1).to_sql unless @location
  end

  # Clamped to valid coordinates before they reach the SQL.
  def latitude(default)
    (params[:lat].presence || default).to_f.clamp(-90.0, 90.0)
  end

  def longitude(default)
    (params[:lon].presence || default).to_f.clamp(-180.0, 180.0)
  end

  def location_params
    params.expect(location: %i[name lat lon])
  end
end
