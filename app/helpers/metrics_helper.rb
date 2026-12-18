module MetricsHelper
  # Load over time as SVG: a line through the bucket averages and, with band,
  # the range from low to peak behind it. rows run oldest first. x places a
  # bucket by its time between from and to, so a gap in the data shows. The
  # gauge reads 0 to 1, so the y axis is fixed to that range. currentColor
  # follows the theme.
  def load_chart(rows, label:, from:, to:, width: 64, height: 16, band: false, **options)
    return if rows.empty?

    span = (to - from).to_f
    x = ->(row) { (width * ((Metric.time_from(row["bucket"]) - from) / span).clamp(0, 1)).round(2) }
    y = ->(value) { (height * (1 - value.to_f.clamp(0, 1))).round(2) }
    points = ->(key) { rows.map { |row| "#{x[row]},#{y[row[key]]}" } }
    shapes = []
    shapes << tag.polygon(points: (points["max_v"] + points["min_v"].reverse).join(" "), class: "fill-current opacity-15") if band
    shapes << tag.polyline(points: points["avg_v"].join(" "), fill: "none", stroke: "currentColor",
                           "stroke-width": 1.5, "vector-effect": "non-scaling-stroke")
    tag.svg(safe_join(shapes), viewBox: "0 0 #{width} #{height}", preserveAspectRatio: "none",
            role: "img", "aria-label": label, **options)
  end
end
