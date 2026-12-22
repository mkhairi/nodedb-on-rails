require "application_system_test_case"

# The hero pattern is decoration. It moves, unless the visitor asks for
# reduced motion.
class HomeTest < ApplicationSystemTestCase
  PATTERN = "document.querySelector('#hero .hero-pattern')".freeze

  test "a demo card lifts on hover, and stays put under reduced motion" do
    visit "/"
    card = find("main a.demo-card[href='/metrics']")
    lift = "new DOMMatrix(getComputedStyle(document.querySelector(\"main a.demo-card[href='/metrics']\")).transform).m42"
    assert_equal 0, evaluate_script(lift)
    card.hover
    page.document.synchronize(2) { raise Capybara::ExpectationNotMet unless evaluate_script(lift).negative? }
    # Basecoat draws the card edge as a 1px ring in box-shadow: the lift keeps it.
    assert_match(/0px 0px 0px 1px/, evaluate_script("getComputedStyle(document.querySelector(\"main a.demo-card[href='/metrics']\")).boxShadow"))

    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [ { name: "prefers-reduced-motion", value: "reduce" } ])
    assert_equal 0, evaluate_script(lift)
    assert_no_browser_errors
  ensure
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [])
  end

  test "the hero pattern drifts and stops under reduced motion" do
    visit "/"
    assert_selector "#hero .hero-pattern[aria-hidden=true]", visible: :all
    assert_equal "none", evaluate_script("getComputedStyle(#{PATTERN}).pointerEvents")
    assert_equal "hero-drift", evaluate_script("getComputedStyle(#{PATTERN}, '::before').animationName")
    assert_equal "hero-flow", evaluate_script("getComputedStyle(#{PATTERN}.querySelector('.hero-flow path')).animationName")
    assert_match(/#hero-grad/, evaluate_script("getComputedStyle(#{PATTERN}.querySelector('.hero-flow path')).stroke"))
    assert_equal %w[#3B82F6 #2DD4BF], evaluate_script("Array.from(document.querySelectorAll('#hero #hero-grad stop'), s => s.getAttribute('stop-color'))")

    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [ { name: "prefers-reduced-motion", value: "reduce" } ])
    assert_equal "none", evaluate_script("getComputedStyle(#{PATTERN}, '::before').animationName")
    assert_equal "none", evaluate_script("getComputedStyle(#{PATTERN}.querySelector('.hero-flow path')).animationName")
    assert_no_browser_errors
  ensure
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [])
  end
end
