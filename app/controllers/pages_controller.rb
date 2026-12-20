# Intro (root) + in-app docs for the demo. The home page probes the daemon
# for its hero facts and per-engine row counts, and degrades when it is down:
# these pages must render even when the daemon is unreachable.
class PagesController < ApplicationController
  GEMS = %w[nodedb-ruby activerecord-nodedb-adapter pg rails].freeze

  # One COUNT per engine card, keyed by the slug the home view uses.
  ENGINE_COUNTS = {
    "articles"  => -> { Article.count },
    "posts"     => -> { Post.count },
    "locations" => -> { Location.count },
    "social"    => -> { SocialNode.count },
    "metrics"   => -> { Metric.count },
    "hourly"    => -> { Metric.hourly_state&.fetch("materialized_buckets") },
    "columnar"  => -> { PageView.count },
    "array"     => -> { ElevationGrid.cell_count },
    "vectors"   => -> { Embedding.count },
    "sparse"    => -> { SparseDoc.count },
    "crdt"      => -> { CrdtNote.count },
    "feed"      => -> { FeedOrder.count },
    "kv"        => -> { KvSession.count },
    "audit"     => -> { AuditLog.count },
    "valid_time" => -> { ValidTimeDemo.count },
    "tenants"   => -> { Tenant.count },
    "rls"       => -> { RlsNote.count },
    "typeguard" => -> { TypeguardDemo.count },
    "procedures" => -> { Warehouse.count },
    "pickups"   => -> { Pickup.count },
    "topics"    => -> { Dispatch.demo.beat_count }
  }.freeze

  def home
    @gem_versions = GEMS.index_with { |name| Gem.loaded_specs[name]&.version&.to_s }
    @daemon_up    = daemon_up?
    config        = ActiveRecord::Base.connection_db_config.configuration_hash
    @endpoint     = "#{[ config[:host], config[:port] ].compact.join(":")}/#{config[:database]}"
    # A down daemon skips every probe: no connect timeout per card.
    @server = (soft { server_facts(ActiveRecord::Base.connection) } if @daemon_up) || {}
    @daemon_version = @server[:nodedb]
    @counts = @daemon_up ? ENGINE_COUNTS.transform_values { |count| soft(&count) } : {}
  end

  def docs
  end

  private

  # Rails connects lazily: active? reads false on a pool entry that has not
  # connected yet. verify! connects it and raises when the daemon is down.
  def daemon_up?
    ActiveRecord::Base.connection_pool.with_connection do |conn|
      conn.verify!
      true
    end
  rescue StandardError
    false
  end

  # The hero facts. Each probe fails on its own, so one stricter command
  # drops its fact and leaves the rest.
  def server_facts(conn)
    version = soft { conn.select_value("SHOW server_version") }.to_s # "15.0 (NodeDB 0.7.1)"
    internal = ServerInfoController::INTERNAL_COLLECTIONS
    {
      nodedb:        version[/NodeDB\s+([\d.]+)/i, 1],
      pg_compat:     version[/\A[\d.]+/],
      round_trip_ms: soft { round_trip_ms(conn) },
      collections:   soft { conn.execute("SHOW COLLECTIONS").to_a.count { |row| !internal.include?(row["name"]) } },
      memory:        soft { memory_facts(conn.show_memory) }
    }
  end

  # daemon_up? has connected, so this times one statement and no connect.
  def round_trip_ms(conn)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    conn.select_value("SELECT 1")
    ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round(1)
  end

  # Nil without a budget: an empty SHOW MEMORY, or a build that renames
  # the columns. The hero then drops the row.
  def memory_facts(rows)
    used   = rows.sum { |row| row["allocated_bytes"].to_i }
    budget = rows.sum { |row| row["limit_bytes"].to_i }
    { used: used, budget: budget } if budget.positive?
  end

  def soft
    yield
  rescue StandardError
    nil
  end
end
