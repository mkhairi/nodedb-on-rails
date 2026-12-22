# One taxi pickup in a NodeDB spatial collection. geom is a GEOMETRY
# column with SPATIAL_INDEX (an R*-tree). ST_Within searches a drawn
# polygon through the index, and h3_latlngtocell bins the pickups into
# H3 cells for the heat layer. geo_h3_to_boundary gives each cell's
# hexagon, so the browser needs no H3 library.
class Pickup < ApplicationRecord
  include NodeDB::Spatial

  self.table_name  = "pickups"
  self.primary_key = "id"

  attribute :id,   :string
  attribute :geom, :string # GeoJSON text on both transports
  attribute :zone, :string
  attribute :fare, :float

  # Disposable demo data: [lng, lat, pickups, spread in degrees] per zone.
  HOTSPOTS = {
    "Midtown"            => [ -73.9855, 40.7549, 160, 0.0070 ],
    "Financial District" => [ -74.0095, 40.7075, 90, 0.0050 ],
    "Upper East Side"    => [ -73.9590, 40.7736, 70, 0.0060 ],
    "Williamsburg"       => [ -73.9571, 40.7140, 50, 0.0050 ],
    "Harlem"             => [ -73.9465, 40.8090, 30, 0.0050 ]
  }.freeze
  TOTAL = HOTSPOTS.values.sum { |spot| spot[2] }

  # Preset areas, [lng, lat] rings closed on the first corner. None is a
  # box, so a bounding-box filter returns the wrong rows.
  AREAS = {
    "Midtown core"    => [ [ -73.9950, 40.7480 ], [ -73.9780, 40.7440 ], [ -73.9680, 40.7560 ], [ -73.9790, 40.7650 ], [ -73.9930, 40.7600 ], [ -73.9950, 40.7480 ] ],
    "Lower Manhattan" => [ [ -74.0190, 40.7000 ], [ -74.0010, 40.7020 ], [ -74.0110, 40.7190 ], [ -74.0190, 40.7000 ] ],
    "Williamsburg"    => [ [ -73.9690, 40.7060 ], [ -73.9470, 40.7080 ], [ -73.9440, 40.7220 ], [ -73.9660, 40.7230 ], [ -73.9690, 40.7060 ] ]
  }.freeze

  # The statement create_spatial sends for db/migrate/024.
  DDL = %(CREATE COLLECTION pickups ("id" TEXT PRIMARY KEY, "geom" GEOMETRY SPATIAL_INDEX, "zone" text, "fare" float) WITH (engine='spatial')).freeze

  RESOLUTIONS = [ 7, 8, 9 ].freeze
  DEFAULT_RESOLUTION = 8
  MAX_CORNERS = 20
  LIST_LIMIT = 50

  # The same rows each call: [id, lng, lat, zone, fare], placed by a
  # seeded normal spread around each hotspot.
  def self.seed_rows
    random = Random.new(2026)
    gauss = -> { Math.sqrt(-2 * Math.log(1 - random.rand)) * Math.cos(2 * Math::PI * random.rand) }
    HOTSPOTS.flat_map do |zone, (lng, lat, count, spread)|
      Array.new(count) do
        [ (lng + gauss.call * spread).round(6), (lat + gauss.call * spread).round(6), zone, (6 + random.rand * 54).round(2) ]
      end
    end.each_with_index.map { |(lng, lat, zone, fare), i| [ format("pk-%03d", i + 1), lng, lat, zone, fare ] }
  end

  # Seed on first visit when the collection is empty.
  def self.ensure!
    seed! if count.zero?
  end

  # TRUNCATE, then one multi-row INSERT.
  def self.seed!
    connection.execute("TRUNCATE pickups")
    values = seed_rows.map { |id, lng, lat, zone, fare| "('#{id}', ST_MakePoint(#{lng}, #{lat}), #{connection.quote(zone)}, #{fare})" }
    connection.execute("INSERT INTO pickups (id, geom, zone, fare) VALUES #{values.join(', ')}")
  end

  def self.heat_sql(res)
    cell = "h3_latlngtocell(ST_Y(geom), ST_X(geom), #{Integer(res)})"
    "SELECT #{cell} AS hex, COUNT(*) AS n, AVG(fare) AS avg_fare, geo_h3_to_boundary(#{cell}) AS ring " \
      "FROM pickups GROUP BY #{cell} ORDER BY n DESC"
  end

  # The H3 cells with their pickup count, mean fare and hexagon ring.
  def self.heat(res)
    connection.select_all(heat_sql(res)).map do |row|
      { hex: row["hex"], count: row["n"].to_i, avg_fare: row["avg_fare"].to_f.round(2),
        ring: JSON.parse(row["ring"]).fetch("coordinates").first }
    end
  end

  # The ring as WKT, built from Floats only.
  def self.wkt(ring) = "POLYGON((#{ring.map { |lng, lat| "#{Float(lng)} #{Float(lat)}" }.join(', ')}))"

  def self.within_sql(ring)
    "SELECT id, zone, fare, ST_X(geom) AS lon, ST_Y(geom) AS lat FROM pickups " \
      "WHERE ST_Within(geom, ST_GeomFromText('#{wkt(ring)}')) ORDER BY fare DESC"
  end

  # NodeDB refuses an aggregate over the ST_Within search itself, and
  # asks for the search wrapped in a subquery.
  def self.summary_sql(ring)
    "SELECT COUNT(*) AS n, SUM(fare) AS fares FROM (SELECT fare FROM pickups " \
      "WHERE ST_Within(geom, ST_GeomFromText('#{wkt(ring)}'))) s"
  end

  # Every pickup inside the ring, plus the count and the fare total. Raises
  # ActiveRecord::StatementInvalid when the server refuses the ring.
  def self.search(ring)
    rows = connection.select_all(within_sql(ring)).to_a
    summary = connection.select_one(summary_sql(ring))
    { rows: rows, count: summary["n"].to_i, fares: summary["fares"].to_f.round(2) }
  end

  # The first line of EXPLAIN. pgwire prefixes it with "Task 1: ".
  def self.plan(ring)
    connection.select_rows("EXPLAIN SELECT id FROM pickups WHERE ST_Within(geom, ST_GeomFromText('#{wkt(ring)}'))").flatten.first.to_s
  end

  # "lng lat,lng lat,..." to a closed ring of Floats. Raises ArgumentError
  # with the reason to show.
  # ponytail: planar rings. The server reads a ring across the antimeridian
  # as the polygon the long way round. Split the ring if that matters.
  def self.parse_area(text)
    corners = text.to_s.split(",").map do |pair|
      lng, lat, extra = pair.split
      lng, lat = Float(lng, exception: false), Float(lat, exception: false)
      unless lng && lat && extra.nil? && lng.between?(-180, 180) && lat.between?(-90, 90)
        raise ArgumentError, "Each corner must be \"lng lat\", with lng from -180 to 180 and lat from -90 to 90."
      end
      [ lng, lat ]
    end
    corners.pop if corners.size > 1 && corners.first == corners.last
    unless corners.size.between?(3, MAX_CORNERS)
      raise ArgumentError, "An area needs 3 to #{MAX_CORNERS} corners, got #{corners.size}."
    end
    corners + [ corners.first ]
  end

  # The ring as the area parameter, without the closing corner.
  def self.area_param(ring) = ring[0...-1].map { |lng, lat| "#{lng} #{lat}" }.join(",")

  # Ray casting, to check ST_Within from Ruby in tests and the smoke.
  def self.inside?(ring, lng, lat)
    ring.each_cons(2).count do |(x1, y1), (x2, y2)|
      (y1 > lat) != (y2 > lat) && lng < x1 + (lat - y1) * (x2 - x1) / (y2 - y1)
    end.odd?
  end

  # The server's message without the adapter prefix: "ERROR:" on pgwire,
  # the SQLSTATE on native.
  def self.server_error(error)
    (error.cause || error).message.lines.first.to_s.strip.sub(/\A(?:ERROR:\s*|[0-9A-Z]{5}:\s*)/, "")
  end
end
