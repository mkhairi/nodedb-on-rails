require "application_system_test_case"

# Turbo declines a link or form whose URL ends in a file extension such as
# .json, and the browser loads it natively: no frame swap, no confirm, no toast.
class KvSessionsTest < ApplicationSystemTestCase
  TOAST = "#toaster .toast".freeze

  setup do
    @prefix = "kvs#{SecureRandom.hex(3)}"
    @keys   = %W[#{@prefix}:a #{@prefix}:cfg.json]
    @keys.each { |key| KvSession.kv_set(key, "1") }
  end

  teardown { @keys.each { |key| KvSession.kv_delete(key) } }

  test "a key ending in .json opens in the pane, steps with a toast and asks before Delete" do
    key = @keys.last
    visit "/kv_sessions/#{@keys.first}?prefix=#{@prefix}"
    execute_script("window.stayed = true")
    find("#list-pane a", text: key).click
    assert_selector "#detail h2", text: key
    assert evaluate_script("window.stayed"), "the row click loaded a new page"
    assert_selector "#list-pane a[aria-current=page]", text: key

    find("button[aria-label='Step #{key} by 1']").click
    assert_selector "#{TOAST} [role=status]", text: "#{key} is now 2."

    accept_confirm { click_on "Delete" }
    assert_selector "#{TOAST} [role=status]", text: "Deleted #{key}."
    assert_nil KvSession.kv_get(key)
    assert_no_browser_errors
  end

  test "a prefix link keeps the key opened by a row click" do
    visit "/kv_sessions?prefix=#{@prefix}"
    find("#list-pane a", text: @keys.last).click
    assert_selector "#detail h2", text: @keys.last

    find("#prefix-filter a", text: "All").click
    assert_selector "#prefix-filter a[aria-current=page]", text: "All"
    assert_selector "#detail h2", text: @keys.last
    assert_no_browser_errors
  end

  # The countdown runs in the page: the server sent the seconds once.
  test "the rate window counts down without a reload" do
    user = "rate_test_#{SecureRandom.hex(4)}"
    KvSession.rate_check!(user)
    visit "/kv_sessions?user=#{user}"
    start = find("[data-countdown-target=seconds]").text.to_i
    assert_selector "[data-countdown-target=seconds]", text: /\A#{start - 2}\z/, wait: 4
    assert_operator find("[data-countdown-target=bar]", visible: :all)["value"].to_f, :<=, start - 2
    assert_no_browser_errors
  ensure
    KvSession.rate_reset!(user)
  end

  # The deadline sits on the element. Moving it near shows the zero state.
  test "the countdown shows the reset line at zero" do
    user = "rate_test_#{SecureRandom.hex(4)}"
    KvSession.rate_check!(user)
    visit "/kv_sessions?user=#{user}"
    assert_selector "[data-countdown-target=running]"
    execute_script("document.querySelector('[data-controller=countdown]').dataset.deadline = Date.now() + 1000")
    assert_text "The window has reset", wait: 4
    assert_no_selector "[data-countdown-target=running]"
    assert_no_browser_errors
  ensure
    KvSession.rate_reset!(user)
  end
end
