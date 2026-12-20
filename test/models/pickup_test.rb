require "test_helper"

# Taxi pickups in a spatial collection: ST_Within over the R*-tree, and H3
# cells as a heat layer. The seed is fixed, so every count is exact.
class PickupTest < ActiveSupport::TestCase
  setup do
    skip_if_daemon_down!
    Pickup.seed! unless Pickup.count == Pickup::TOTAL
  end

  test "seed! writes the same fixed set of pickups each run" do
    first = Pickup.seed_rows.first
    Pickup.seed!
    assert_equal Pickup::TOTAL, Pickup.count
    assert_equal first, Pickup.seed_rows.first
    row = Pickup.find(first[0])
    assert_equal({ "type" => "Point", "coordinates" => [ first[1], first[2] ] }, JSON.parse(row.geom))
  end

  test "ST_Within returns exactly the pickups inside each preset polygon" do
    Pickup::AREAS.each do |name, ring|
      want = Pickup.seed_rows.select { |_, lng, lat| Pickup.inside?(ring, lng, lat) }.map(&:first).sort
      got = Pickup.search(ring)
      assert_operator want.size, :>, 0, "#{name}: the preset holds no pickup"
      assert_equal want, got[:rows].map { |row| row["id"] }.sort, name
      assert_equal want.size, got[:count], name
      fares = Pickup.seed_rows.select { |row| want.include?(row[0]) }.sum { |row| row[4] }
      assert_in_delta fares, got[:fares], 0.01, name
    end
  end

  test "ST_Within tests the polygon, not its bounding box" do
    ring = Pickup::AREAS.fetch("Lower Manhattan")
    lngs, lats = ring.transpose
    in_box = Pickup.seed_rows.select { |_, lng, lat| lng.between?(*lngs.minmax) && lat.between?(*lats.minmax) }
    outside = in_box.reject { |_, lng, lat| Pickup.inside?(ring, lng, lat) }.map(&:first)
    assert_operator outside.size, :>, 0, "no seeded pickup sits in the box but outside the triangle"
    assert_empty outside & Pickup.search(ring)[:rows].map { |row| row["id"] }
  end

  test "the H3 heat layer counts every pickup once, at each resolution" do
    sizes = Pickup::RESOLUTIONS.map do |res|
      cells = Pickup.heat(res)
      assert_equal Pickup::TOTAL, cells.sum { |cell| cell[:count] }, "res #{res}"
      ring = cells.first[:ring]
      assert_equal ring.first, ring.last, "res #{res}: the hex ring is not closed"
      assert_equal 7, ring.size, "res #{res}: a hexagon has six corners"
      # GeoJSON order is [lng, lat]. h3_latlngtocell takes lat first.
      assert_in_delta(-73.97, ring.first[0], 0.2, "res #{res}: lng")
      assert_in_delta 40.75, ring.first[1], 0.2, "res #{res}: lat"
      cells.size
    end
    assert_equal sizes.sort, sizes, "a finer resolution has no fewer cells"
  end

  test "the plan reads the spatial index" do
    assert_includes Pickup.plan(Pickup::AREAS.values.first), "Spatial(Scan"
  end

  test "parse_area closes the ring and refuses anything but numbers in range" do
    assert_equal [ [ -74.0, 40.7 ], [ -73.9, 40.7 ], [ -73.95, 40.8 ], [ -74.0, 40.7 ] ],
                 Pickup.parse_area("-74 40.7,-73.9 40.7,-73.95 40.8")
    assert_equal 4, Pickup.parse_area("1 1,2 1,2 2,1 1").size, "a closed ring is not closed twice"
    [
      "-74 40.7,-73.9 40.7",                      # two corners
      "-74 40.7,-73.9 40.7,abc 40.8",             # not a number
      "-74 40.7,-73.9 40.7,-73.95 95",            # past a pole
      "-181 40.7,-73.9 40.7,-73.95 40.8",         # past the antimeridian
      "1e400 40.7,-73.9 40.7,-73.95 40.8",        # Infinity
      "-74 40.7 9,-73.9 40.7,-73.95 40.8",        # a third number
      "-74 40.7,-73.9 40.7,-73.95 40.8')) OR 1=1", # text after a number
      Array.new(Pickup::MAX_CORNERS + 1) { |i| "-74.#{i} 40.7" }.join(",")
    ].each { |text| assert_raises(ArgumentError, text) { Pickup.parse_area(text) } }
  end

  test "a ring that crosses itself raises the server's error" do
    bowtie = Pickup.parse_area("-74.0 40.74,-73.97 40.76,-73.97 40.74,-74.0 40.76")
    error = assert_raises(ActiveRecord::StatementInvalid) { Pickup.search(bowtie) }
    assert_equal "invalid function call: invalid geometry in st_within: shell: ring crosses itself", Pickup.server_error(error)
  end
end
