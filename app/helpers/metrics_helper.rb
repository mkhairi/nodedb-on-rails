module MetricsHelper
  # Load over time as SVG: a line through the bucket averages. With band, the
  # low-to-peak range sits behind it. rows run oldest first. A point sits at
  # the middle of its bucket of length step, clipped to the window from..to,
  # so a gap in the data shows. The gauge reads 0 to 1, so the y axis is fixed
  # to that range. currentColor follows the theme.
  def load_chart(rows, label:, from:, to:, step: 0, width: 64, height: 16, band: false, **options)
    return if rows.empty?

    span = (to - from).to_f
    x = lambda do |row|
      start = Metric.time_from(row["bucket"])
      low, high = [ start, from ].max, [ start + step, to ].min
      (width * ((low + (high - low) / 2 - from) / span).clamp(0, 1)).round(2)
    end
    y = ->(value) { (height * (1 - value.to_f.clamp(0, 1))).round(2) }
    points = ->(key) { rows.map { |row| "#{x[row]},#{y[row[key]]}" } }
    shapes = []
    shapes << tag.polygon(points: (points["max_v"] + points["min_v"].reverse).join(" "), class: "fill-current opacity-15") if band
    line = points["avg_v"]
    line *= 2 if line.one? # a lone bucket draws as a dot
    shapes << tag.polyline(points: line.join(" "), fill: "none", stroke: "currentColor", "stroke-width": 1.5,
                           "stroke-linecap": "round", "vector-effect": "non-scaling-stroke")
    tag.svg(safe_join(shapes), viewBox: "0 0 #{width} #{height}", preserveAspectRatio: "none",
            role: "img", "aria-label": label, **options)
  end
end
