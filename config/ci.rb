# Run using bin/ci. The tests need NodeDB on pgwire and native, so this is the
# gate before a merge. GitHub CI runs the scans and lint only.

CI.run do
  step "Style: Ruby", "bin/rubocop"

  step "Security: Gem audit", "bin/bundler-audit check --update"
  step "Security: Importmap vulnerability audit", "bin/importmap audit"
  step "Security: Brakeman code analysis", "bin/brakeman --quiet --no-pager --exit-on-warn --exit-on-error"

  step "Tests: Rails, pgwire and native", "bin/rails test:both_transports"
  step "Tests: System, pgwire", "env NODEDB_REQUIRE_DAEMON=1 bin/rails test:system"
  step "Tests: Engine smoke, pgwire", "bin/rails runner scripts/feature_smoke.rb"
  step "Tests: Engine smoke, native", "env NODEDB_TRANSPORT=native bin/rails runner scripts/feature_smoke.rb"
end
