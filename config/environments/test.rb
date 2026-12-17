require "active_support/core_ext/integer/time"

Rails.application.configure do
  config.enable_reloading = false
  config.eager_load = false
  config.consider_all_requests_local = true

  config.action_controller.perform_caching = false
  config.action_controller.allow_forgery_protection = false

  config.cache_store = :null_store

  # Store uploaded files on the local file system in a temporary directory.
  config.active_storage.service = :test

  # Tell Action Mailer not to deliver emails to the real world.
  # The :test delivery method accumulates sent emails in the
  # ActionMailer::Base.deliveries array.
  config.action_mailer.delivery_method = :test

  # Set host to be used by links generated in mailer templates.
  config.action_mailer.default_url_options = { host: "example.com" }

  config.action_dispatch.show_exceptions = :rescuable
  config.active_record.dump_schema_after_migration = false
  # Tests share the `default` database with development. With this on,
  # rails/test_help runs db:test:prepare when the schema checksum differs,
  # which purges every collection and reloads db/schema.rb.
  config.active_record.maintain_test_schema = false

  config.active_support.deprecation = :stderr
  config.active_support.disallowed_deprecation = :raise
  config.active_support.disallowed_deprecation_warnings = []

  config.i18n.raise_on_missing_translations = false

  # Surface real errors in test output instead of HTML-formatted dumps.
  config.exceptions_app = nil
end
