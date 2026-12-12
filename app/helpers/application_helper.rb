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

  # "native" or "pgwire", read from the pool config. Opens no connection.
  def transport_label
    ActiveRecord::Base.connection_db_config.configuration_hash[:transport].to_s == "native" ? "native" : "pgwire"
  end
end
