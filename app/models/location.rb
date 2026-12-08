class Location < ApplicationRecord
  self.table_name  = "locations"
  self.primary_key = "id"

  attribute :id,   :string
  attribute :name, :string
  attribute :lat,  :float
  attribute :lon,  :float

  validates :name, presence: true
  validates :lat,  presence: true, numericality: true
  validates :lon,  presence: true, numericality: true

  before_create { self.id ||= SecureRandom.uuid }

  # Geodesic distance in metres from each row to a point. The columns
  # are plain floats, so ST_Point() builds the geometry per row.
  def self.distance_expr(lat:, lon:)
    "ST_Distance(ST_Point(lon, lat), ST_Point(#{lon.to_f}, #{lat.to_f}))"
  end

  def self.nearest_sql(lat:, lon:, limit: 3)
    "SELECT id, name, lat, lon, #{distance_expr(lat: lat, lon: lon)} AS dist_m " \
    "FROM locations ORDER BY dist_m LIMIT #{limit.to_i}"
  end

  def self.within_sql(lat:, lon:, meters:)
    expr = distance_expr(lat: lat, lon: lon)
    "SELECT id, name, lat, lon, #{expr} AS dist_m " \
    "FROM locations WHERE #{expr} <= #{meters.to_f} ORDER BY dist_m"
  end

  # Rows as hashes with a Float `dist_m` (pgwire returns it as text).
  # A row with no distance is left out: NULL is not zero metres.
  def self.distance_rows(sql)
    connection.select_all(sql).filter_map do |row|
      row.merge("dist_m" => row["dist_m"].to_f) unless row["dist_m"].nil?
    end
  end
end
