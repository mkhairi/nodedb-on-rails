class ElevationGridsController < ApplicationController
  layout "split"

  DOMAIN  = ElevationGrid::DOMAIN
  MAX     = DOMAIN.end
  HEIGHTS = ElevationGrid::HEIGHT_RANGE

  # Every render loads the list: one row per lat over the whole grid.
  before_action :load_list, except: %i[create destroy]

  # A bound outside 0..29 clamps and a missing or non-numeric one takes the
  # edge of the grid. Reversed bounds swap. The band takes lat or lon only.
  # Anything else reads as lat.
  def index
    @window    = { lon: range_param(:lon_min, :lon_max), lat: range_param(:lat_min, :lat_max) }
    @band      = ElevationGrid::BANDS.include?(params[:band]) ? params[:band] : "lat"
    @slice_sql = ElevationGrid.slice_sql(**@window)
    @band_sql  = ElevationGrid.band_sql(by: @band, reducer: "mean", **@window)
    @count_sql = ElevationGrid.count_sql
    @total     = ElevationGrid.cell_count
    @cells     = ElevationGrid.slice(**@window)
    @bands     = ElevationGrid.band_stats(by: @band, **@window)
    @series    = heatmap_series
  end

  # One lat row: its cells along lon. Only the plain number is the id, so
  # 010 or +4 is missing and every row has one URL.
  def show
    @lat = DOMAIN.find { |lat| lat.to_s == params[:id] }
    return render_missing(ElevationGrid, "row", back: elevation_grids_path, sql: @list_sql) unless @lat

    @row_sql = ElevationGrid.slice_sql(lon: DOMAIN, lat: @lat..@lat)
    @cells   = ElevationGrid.slice(lon: DOMAIN, lat: @lat..@lat)
  end

  # The form takes its values from the query: a row's lat, a cell to
  # resurvey, or the values of a refused survey.
  def new
    @survey = { lon: 12, lat: 7, height: 42.5, label: "ridge" }.merge(params.permit(:lon, :lat, :height, :label).to_h.symbolize_keys)
  end

  # An insert at existing coordinates overwrites the cell.
  def create
    lon, lat = coordinate(params[:lon]), coordinate(params[:lat])
    height   = Float(params[:height].to_s, exception: false)
    label    = params[:label].to_s

    errors = []
    errors << "Lon must be a whole number from 0 to #{MAX}. Example: 12." unless lon
    errors << "Lat must be a whole number from 0 to #{MAX}. Example: 7." unless lat
    unless height && HEIGHTS.cover?(height)
      errors << "Height must be a number from #{HEIGHTS.begin.to_i} to #{HEIGHTS.end.to_i}. Example: 42.5."
    end
    errors << "Label must be one of #{ElevationGrid::LABELS.join(', ')}. Example: ridge." unless ElevationGrid::LABELS.include?(label)
    return redirect_to(new_elevation_grid_path(params.permit(:lon, :lat, :height, :label)), alert: errors.join(" ")) if errors.any?

    ElevationGrid.upsert_cells([ [ lon, lat, height, label ] ])
    redirect_to elevation_grid_path(lat), notice: "Surveyed lon #{lon}, lat #{lat}: #{height.round(3)} m, #{label}."
  rescue => e
    redirect_to new_elevation_grid_path(params.permit(:lon, :lat, :height, :label)), alert: "Survey failed: #{e.message}"
  end

  # Routed as DELETE /elevation_grids/cell, because a cell has no id.
  def destroy
    lon, lat = coordinate(params[:lon]), coordinate(params[:lat])
    unless lon && lat
      return redirect_to(elevation_grids_path, status: :see_other,
                         alert: "Lon and lat must be whole numbers from 0 to #{MAX}. Example: lon 12, lat 7.")
    end

    ElevationGrid.delete_cell(lon, lat)
    redirect_to elevation_grid_path(lat), notice: "No cell remains at lon #{lon}, lat #{lat}.", status: :see_other
  rescue => e
    redirect_to elevation_grids_path, alert: "Remove failed: #{e.message}", status: :see_other
  end

  private

  # count, mean and max per lat from ARRAY_AGG, and every cell for the strips.
  def load_list
    @list_sql = ElevationGrid.band_sql(by: "lat", reducer: "mean", lon: DOMAIN, lat: DOMAIN)
    @rows     = ElevationGrid.band_stats(by: "lat", lon: DOMAIN, lat: DOMAIN).index_by { |row| row[:band] }
    @strips   = ElevationGrid.slice(lon: DOMAIN, lat: DOMAIN).group_by { |_lon, lat, *| lat }
    @top      = [ @rows.values.map { |row| row[:max] }.max.to_f, 1.0 ].max
  end

  # Base 10 on purpose: a bare Integer() reads "010" as octal and "0x10" as hex.
  def to_int(value)
    Integer(value.to_s, 10, exception: false)
  end

  # A whole number inside the grid, or nil.
  def coordinate(value)
    number = to_int(value)
    number if number&.between?(0, MAX)
  end

  def range_param(min_key, max_key)
    low  = (to_int(params[min_key]) || 0).clamp(0, MAX)
    high = (to_int(params[max_key]) || MAX).clamp(0, MAX)
    low > high ? high..low : low..high
  end

  # One series per lat, lowest lat first. ApexCharts draws the first series
  # as the bottom row, so the highest lat lands on top. A cell nobody
  # surveyed has y null.
  def heatmap_series
    heights = @cells.to_h { |lon, lat, height, _label| [ [ lon, lat ], height ] }
    @window[:lat].map do |lat|
      { name: lat.to_s, data: @window[:lon].map { |lon| { x: lon, y: heights[[ lon, lat ]] } } }
    end
  end
end
