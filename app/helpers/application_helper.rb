module ApplicationHelper
  ENGINE_COLOR = {
    "document_strict" => "azure",
    "timeseries"      => "lime",
    "kv"              => "yellow",
    "spatial"         => "green",
    "columnar"        => "purple",
    "array"           => "sky",
    "graph"           => "pink",
    "fts"             => "orange",
    "vector"          => "indigo",
    "schemaless"      => "secondary"
  }.freeze

  def engine_color(engine)
    ENGINE_COLOR.fetch(engine.to_s, "secondary")
  end

  def engine_color_class(engine)
    color = engine_color(engine)
    "text-#{color}-600" unless %w[azure secondary].include?(color)
  end

  # "native" or "pgwire", read from the pool config. Opens no connection.
  def transport_label
    ActiveRecord::Base.connection_db_config.configuration_hash[:transport].to_s == "native" ? "native" : "pgwire"
  end

  # A bar of a search score, relative to the best score of the list. The
  # number stands beside it, so screen readers skip the bar. Returns nil when
  # the best score is not positive.
  def score_meter(score, top)
    tag.meter(min: 0, max: top, value: score, class: "h-1.5 w-16", "aria-hidden": true) if top.to_f.positive?
  end
end
