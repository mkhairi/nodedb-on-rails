# The "Code" dialog of a demo page: its migrations, models and controller,
# read from disk, so the code is the code that runs.
class SourcesController < ApplicationController
  # Demo (its controller name) to its migrations and models. A request picks a
  # key and never names a file. A demo lists the models its controller and
  # views call, and the models those call.
  DEMOS = {
    "articles"        => [ %w[001_create_articles], %w[article live_select] ],
    "audit_logs"      => [ %w[008_create_audit_logs], %w[audit_log] ],
    "crdt_notes"      => [ %w[017_create_crdt_notes], %w[crdt_note] ],
    "elevation_grids" => [ %w[015_create_elevation_array], %w[elevation_grid] ],
    "embeddings"      => [ %w[007_create_embeddings], %w[embedding graph_rag] ],
    "kv_sessions"     => [ %w[004_create_sessions], %w[kv_session wire_read] ],
    "locations"       => [ %w[005_create_locations], %w[location] ],
    "metrics"         => [ %w[003_create_metrics], %w[metric system_sampler] ],
    "order_feeds"     => [ %w[018_create_order_feed], %w[feed_order feed_receipt feed_station] ],
    "page_views"      => [ %w[013_create_page_views], %w[page_view] ],
    "pickups"         => [ %w[024_create_pickups], %w[pickup] ],
    "posts"           => [ %w[006_create_posts], %w[post] ],
    "procedures"      => [ %w[023_create_warehouse], %w[warehouse] ],
    "rls"             => [ %w[019_create_rls_demo], %w[rls_note rls_user rls_session] ],
    "server_info"     => [ [], %w[audit_chain] ],
    "social_nodes"    => [ %w[002_create_social], %w[social_node] ],
    "sparse_docs"     => [ %w[016_create_sparse_docs], %w[sparse_doc] ],
    "stored_files"    => [ %w[010_create_stored_files], %w[stored_file file_blob] ],
    "tenants"         => [ %w[009_create_tenant_registry], %w[tenant tenant_session] ],
    "topics"          => [ %w[025_create_heartbeats], %w[dispatch] ],
    "typeguards"      => [ %w[020_create_profiles], %w[typeguard_demo] ],
    "valid_times"     => [ %w[021_create_rate_plans], %w[valid_time_demo] ]
  }.freeze

  # [kind, path] of each file of a demo, in reading order.
  def self.files(demo)
    migrations, models = DEMOS.fetch(demo)
    migrations.map { |name| [ "Migration", "db/migrate/#{name}.rb" ] } +
      models.map { |name| [ "Model", "app/models/#{name}.rb" ] } <<
      [ "Controller", "app/controllers/#{demo}_controller.rb" ]
  end

  def show
    @demo = DEMOS.keys.find { |name| name == params[:demo] }
    raise ActionController::RoutingError, "No demo has this name" unless @demo

    @files = self.class.files(@demo).map { |kind, path| [ kind, path, Rails.root.join(path).read ] }
    @actions = "#{@demo}_controller".camelize.constantize.action_methods
  end
end
