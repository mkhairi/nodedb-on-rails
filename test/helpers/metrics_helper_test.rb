require "test_helper"

class MetricsHelperTest < ActionView::TestCase
  test "a bucket sits at its time on the window and the y axis reads 0 to 1" do
    from = Time.utc(2026, 1, 1)
    rows = [ [ from, 0.0 ], [ from + 12.hours, 0.5 ], [ from + 24.hours, 1.0 ] ]
             .map { |at, value| { "bucket" => at.iso8601, "min_v" => value, "avg_v" => value, "max_v" => value } }

    svg = load_chart(rows, label: "load", from: from, to: from + 48.hours, width: 100, height: 10)

    assert_includes svg, %(points="0.0,10.0 25.0,5.0 50.0,0.0")
    assert_includes svg, %(aria-label="load")
    assert_nil load_chart([], label: "load", from: from, to: from + 48.hours)
  end
end
