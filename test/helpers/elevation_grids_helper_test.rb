require "test_helper"

class ElevationGridsHelperTest < ActionView::TestCase
  test "the profile stands one bar per surveyed lon on 0 m" do
    cells = [ [ 0, 4, 0.0, "plain" ], [ 1, 4, 50.0, "slope" ], [ 29, 4, 100.0, "ridge" ], [ 3, 4, -50.0, "valley" ] ]
    svg = height_profile(cells, low: -50.0, high: 100.0, label: "lat 4", width: 30, height: 15)
    bars = Nokogiri::HTML5.fragment(svg).css("rect").map { |bar| %w[x y height].map { |key| bar[key].to_f } }
    # x is lon plus a 0.15 margin. 0 m sits at y 10. A zero height keeps 1 unit.
    assert_equal [ [ 0.15, 10.0, 1.0 ], [ 1.15, 5.0, 5.0 ], [ 29.15, 0.0, 10.0 ], [ 3.15, 10.0, 5.0 ] ], bars
    assert_nil height_profile([], low: 0.0, high: 1.0, label: "lat 4")

    # With 0 m on the floor, a 0 m bar still shows inside the box.
    floor = Nokogiri::HTML5.fragment(height_profile([ [ 2, 4, 0.0, "plain" ] ], low: 0.0, high: 100.0, label: "lat 4", width: 30, height: 15))
    assert_equal [ 14.0, 1.0 ], %w[y height].map { |key| floor.at_css("rect")[key].to_f }
  end

  test "the strip places a block per surveyed lon, darker when higher" do
    svg = Nokogiri::HTML5.fragment(cell_strip([ [ 3, 4, 0.0, "plain" ], [ 7, 4, 120.0, "ridge" ] ], top: 120.0))
    assert_equal [ [ "3", "0.2" ], [ "7", "1.0" ] ], svg.css("rect").map { |rect| [ rect["x"], rect["fill-opacity"] ] }
  end
end
