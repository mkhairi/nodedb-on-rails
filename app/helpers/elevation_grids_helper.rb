module ElevationGridsHelper
  # Height along lon as SVG: one bar per surveyed lon, standing on 0 m, so
  # an unsurveyed lon shows as a gap. cells are [lon, lat, height, label].
  # low..high is the y range and holds 0.
  def height_profile(cells, low:, high:, label:, width: 600, height: 160, **options)
    return if cells.empty?

    slot = width / ElevationGrid::SIZE.to_f
    y    = ->(metres) { height * (high - metres) / (high - low).to_f }
    bars = cells.map do |lon, _lat, metres, _label|
      top, bottom = [ y[metres], y[0] ].minmax
      top = [ top, height - 1 ].min # a bar near 0 m keeps 1 unit inside the box
      tag.rect(x: (lon * slot + (slot * 0.15)).round(2), y: top.round(2), width: (slot * 0.7).round(2),
               height: [ bottom - top, 1 ].max.round(2), class: "fill-current")
    end
    tag.svg(safe_join(bars), viewBox: "0 0 #{width} #{height}", preserveAspectRatio: "none", role: "img", "aria-label": label, **options)
  end

  # One lat row as a strip of SIZE blocks: a surveyed cell is a block, darker
  # the higher it is. top is the height that draws at full strength.
  def cell_strip(cells, top:, **options)
    blocks = cells.map do |lon, _lat, height, _label|
      tag.rect(x: lon, width: 1, height: 1, class: "fill-current", "fill-opacity": (0.2 + (0.8 * (height / top).clamp(0, 1))).round(2))
    end
    tag.svg(safe_join(blocks), viewBox: "0 0 #{ElevationGrid::SIZE} 1", preserveAspectRatio: "none", "aria-hidden": true, **options)
  end
end
