require "active_support/core_ext/integer/time"

Rails.application.configure do
  config.cache_classes = false
  config.eager_load = false
  config.consider_all_requests_local = true
  config.hosts << "nodedb.lab.my"
  config.hosts << "nodedb.labs.my"
  config.server_timing = true
  config.action_controller.perform_caching = false
  config.action_controller.enable_fragment_cache_logging = true
  config.cache_store = :memory_store
  config.action_dispatch.show_exceptions = :all
  config.active_support.deprecation = :log
  config.active_support.disallowed_deprecation = :raise
  config.active_record.migration_error = :page_load
  config.active_record.verbose_query_logs = true
  config.action_view.annotate_rendered_view_with_filenames = true
  config.action_controller.raise_on_missing_callback_actions = true

  # Store uploaded files on the local file system (see config/storage.yml for options).
  config.active_storage.service = :local

  # Don't care if the mailer can't send.
  config.action_mailer.raise_delivery_errors = false

  # Make template changes take effect immediately.
  config.action_mailer.perform_caching = false

  # Set localhost to be used by links generated in mailer templates.
  config.action_mailer.default_url_options = { host: "localhost", port: 3000 }

  # Highlight code that enqueued background job in logs.
  config.active_job.verbose_enqueue_logs = true

  config.assets.compile = true if config.respond_to?(:assets)
end
