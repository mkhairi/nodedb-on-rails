source "https://rubygems.org"

gem "rails", "~> 8.1"
gem "pg",    "~> 1.5"

gem "propshaft"
gem "puma", ">= 6.0"
# Use JavaScript with ESM import maps [https://github.com/rails/importmap-rails]
gem "importmap-rails"
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"
# Pages of the list panes [https://ddnexus.github.io/pagy]
gem "pagy", "~> 43.9"
# Build JSON APIs with ease [https://github.com/rails/jbuilder]
gem "jbuilder"
# Use Tailwind CSS [https://github.com/rails/tailwindcss-rails]
gem "tailwindcss-rails"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ windows jruby ]

# Solid Cache, Solid Queue and Solid Cable are left out: each needs a database
# of its own. Production uses the in-process adapters instead.

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

# Deploy this application anywhere as a Docker container [https://kamal-deploy.org]
gem "kamal", require: false

# Add HTTP asset caching/compression and X-Sendfile acceleration to Puma [https://github.com/basecamp/thruster/]
gem "thruster", require: false

# Use Active Storage variants [https://guides.rubyonrails.org/active_storage_overview.html#transforming-images]
# Version 2 needs ruby-vips or mini_magick in this Gemfile before a variant works.
gem "image_processing", "~> 2.3"

# System gauges for the realtime timeseries demo (/metrics).
gem "sys-filesystem"
gem "sys-cpu"
gem "get_process_mem"

# NodeDB gems. Both are alpha. A local Gemfile.local (gitignored) can
# override these with `path:` sources for monorepo development. It needs
# a `lockfile` line, see the README, or Bundler rewrites Gemfile.lock.
local_override = File.expand_path("Gemfile.local", __dir__)
if File.exist?(local_override)
  eval_gemfile(local_override)
else
  gem "nodedb-ruby",                 github: "mkhairi/nodedb-ruby",                 branch: "main"
  gem "activerecord-nodedb-adapter", github: "mkhairi/activerecord-nodedb-adapter", branch: "main"
end

group :development do
  gem "web-console"
end

group :development, :test do
  gem "rspec-rails", "~> 8.0"
  gem "factory_bot_rails", "~> 6.4"
  gem "debug", platforms: %i[mri windows], require: "debug/prelude"

  # Audits gems for known security defects (use config/bundler-audit.yml to ignore issues)
  gem "bundler-audit", require: false

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false
end

group :test do
  # Use system testing [https://guides.rubyonrails.org/testing.html#system-testing]
  gem "capybara"
  gem "selenium-webdriver"
end
