module LocationsHelper
  def map_points(locations)
    locations.select { |l| l.lat && l.lon }.map { |l| { id: l.id, name: l.name, lat: l.lat, lon: l.lon } }
  end
end
