require "application_system_test_case"

# The hero pattern is decoration. It moves, unless the visitor asks for
# reduced motion.
class HomeTest < ApplicationSystemTestCase
  PATTERN = "document.querySelector('#hero .hero-pattern')".freeze

  test "the hero pattern drifts and stops under reduced motion" do
    visit "/"
    assert_selector "#hero .hero-pattern[aria-hidden=true]", visible: :all
    assert_equal "none", evaluate_script("getComputedStyle(#{PATTERN}).pointerEvents")
    assert_equal "hero-drift", evaluate_script("getComputedStyle(#{PATTERN}, '::before').animationName")
    assert_equal "hero-flow", evaluate_script("getComputedStyle(#{PATTERN}.querySelector('.hero-flow path')).animationName")

    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [ { name: "prefers-reduced-motion", value: "reduce" } ])
    assert_equal "none", evaluate_script("getComputedStyle(#{PATTERN}, '::before').animationName")
    assert_equal "none", evaluate_script("getComputedStyle(#{PATTERN}.querySelector('.hero-flow path')).animationName")
    assert_no_browser_errors
  ensure
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [])
  end
end
