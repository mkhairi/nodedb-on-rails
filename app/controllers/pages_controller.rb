# Intro (root) + in-app docs for the demo. The home page probes the daemon
# for its version and per-engine row counts, and degrades when it is down:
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
    "columnar"  => -> { PageView.count },
    "array"     => -> { ElevationGrid.cell_count },
    "vectors"   => -> { Embedding.count },
    "sparse"    => -> { SparseDoc.count },
    "crdt"      => -> { CrdtNote.count },
    "feed"      => -> { FeedOrder.count },
    "kv"        => -> { KvSession.count },
    "audit"     => -> { AuditLog.count },
    "tenants"   => -> { Tenant.count }
  }.freeze

  def home
    @gem_versions = GEMS.index_with { |name| Gem.loaded_specs[name]&.version&.to_s }
    @daemon_up    = daemon_up?
    # A down daemon skips every probe: no connect timeout per card.
    version = @daemon_up ? soft { ActiveRecord::Base.connection.nodedb_version } : nil
    @daemon_version = version unless version == "unknown"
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

  def soft
    yield
  rescue StandardError
    nil
  end
end
