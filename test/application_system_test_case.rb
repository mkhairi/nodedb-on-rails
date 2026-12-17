require "test_helper"

# Capybara 3.40 clears storage between tests through CDP with origin "*".
# Chrome 158 rejects "*": name the test server's origin. Remove this once a
# Capybara release sends a real origin.
raise "Capybara #{Capybara::VERSION}: check the storage patch in #{__FILE__}" unless Capybara::VERSION == "3.40.0"
require "capybara/selenium/driver"
Capybara::Selenium::Driver::ChromeDriver.prepend(Module.new do
  private def execute_cdp(cmd, params = {})
    params = params.merge(origin: Capybara.current_session.server.base_url) if params[:origin] == "*"
    super
  end
end)

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [ 1440, 900 ] do |options|
    options.add_option("goog:loggingPrefs", { browser: "ALL" })
  end

  # Drain the browser log, so each test sees only its own entries.
  setup do
    skip_if_daemon_down!
    browser_errors
  end

  # Fails on any SEVERE browser log entry since the last read.
  def assert_no_browser_errors(ignore: nil)
    errors = browser_errors.reject { |message| ignore && message.match?(ignore) }
    assert_empty errors, "browser errors:\n#{errors.join("\n")}"
  end

  # Counts the requests whose path starts with prefix while the block runs.
  # The test server runs in this process, so its notifications arrive here.
  def count_requests(prefix)
    count = 0
    counter = ->(*, payload) { count += 1 if payload[:path].start_with?(prefix) }
    ActiveSupport::Notifications.subscribed(counter, "process_action.action_controller") { yield }
    count
  end

  private

  def browser_errors
    page.driver.browser.logs.get(:browser).select { |entry| entry.level == "SEVERE" }.map(&:message)
  end
end
