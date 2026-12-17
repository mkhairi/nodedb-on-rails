class ElevationGridsController < ApplicationController
  MAX     = ElevationGrid::DOMAIN.end
  HEIGHTS = ElevationGrid::HEIGHT_RANGE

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
  rescue => e
    @error   = e.message
    @total   ||= 0
    @cells   ||= []
    @bands   ||= []
    @series  ||= []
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
    return redirect_to(elevation_grids_path, alert: errors.join(" ")) if errors.any?

    ElevationGrid.upsert_cells([ [ lon, lat, height, label ] ])
    redirect_to elevation_grids_path, notice: "Surveyed lon #{lon}, lat #{lat}: #{height.round(3)} m, #{label}."
  rescue => e
    redirect_to elevation_grids_path, alert: "Survey failed: #{e.message}"
  end

  # Routed as DELETE /elevation_grids/cell, because a cell has no id.
  def destroy
    lon, lat = coordinate(params[:lon]), coordinate(params[:lat])
    unless lon && lat
      return redirect_to(elevation_grids_path, status: :see_other,
                         alert: "Lon and lat must be whole numbers from 0 to #{MAX}. Example: lon 12, lat 7.")
    end

    ElevationGrid.delete_cell(lon, lat)
    redirect_to elevation_grids_path, notice: "No cell remains at lon #{lon}, lat #{lat}.", status: :see_other
  rescue => e
    redirect_to elevation_grids_path, alert: "Remove failed: #{e.message}", status: :see_other
  end

  private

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
