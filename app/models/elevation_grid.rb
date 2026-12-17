# A terrain grid on the NodeDB array engine. An array holds cells addressed
# by integer coordinates, here lon and lat, and each cell has typed
# attributes. The adapter creates and drops an array with create_array and
# drop_array. It has no helper for array reads and writes, so those are raw
# SQL through the connection. Only integers, formatted floats and the
# LABELS whitelist reach the SQL text, and a label also goes through `quote`.
# Slice and aggregate rows arrive in no fixed order and can arrive as
# strings, so the readers cast the values and sort the rows.
class ElevationGrid
  NAME   = "elevation".freeze
  SIZE   = 30
  # Coordinates run 0..29 on both dimensions.
  DOMAIN = (0..(SIZE - 1)).freeze

  # ARRAY_SLICE row limit. It sits above the 900 cells of the grid.
  SLICE_LIMIT = 1000
  # Cells per INSERT statement.
  BATCH = 50

  LABELS   = %w[ridge slope valley plain].freeze
  # The dimension an aggregate groups by.
  BANDS    = %w[lat lon].freeze
  REDUCERS = %w[count mean min max].freeze

  # A height outside this range is an error. It keeps the SQL float short.
  HEIGHT_RANGE = (-1_000.0..10_000.0).freeze

  # The lowest height of each label, lowest label first.
  LABEL_FLOORS = { "valley" => HEIGHT_RANGE.begin, "plain" => 20.0, "slope" => 45.0, "ridge" => 80.0 }.freeze

  class << self
    # The same array as migration 015. Raises StatementInvalid with
    # "already exists" on a second run.
    def create!(name: NAME)
      connection.create_array(array_name(name), dims: { lon: DOMAIN, lat: DOMAIN },
        attrs: { height: :float64, label: :string }, tile_extents: [ 10, 10 ], cell_order: :hilbert)
    end

    # DROP COLLECTION does not remove an array. DROP ARRAY does.
    def drop!(name: NAME)
      connection.drop_array(array_name(name), if_exists: true)
    end

    # Reads see unflushed cells too. Every write flushes anyway.
    def flush!(name: NAME)
      connection.execute("SELECT ARRAY_FLUSH('#{array_name(name)}')")
    end

    # A cell is [lon, lat, height, label]. An insert at existing coordinates
    # overwrites the cell, so the call is idempotent.
    def upsert_cells(cells, name: NAME)
      cells.each_slice(BATCH) do |batch|
        connection.execute("INSERT INTO ARRAY #{array_name(name)} #{batch.map { |cell| cell_sql(*cell) }.join(', ')}")
      end
      flush!(name: name)
    end

    def delete_cell(lon, lat, name: NAME)
      connection.execute("DELETE FROM ARRAY #{array_name(name)} WHERE COORDS IN ((#{Integer(lon)}, #{Integer(lat)}))")
      flush!(name: name)
    end

    # The cells inside a window. `lon` and `lat` are inclusive integer ranges.
    def slice_sql(lon:, lat:, name: NAME)
      "SELECT * FROM ARRAY_SLICE('#{array_name(name)}', '#{window_sql(lon, lat)}', " \
      "['height', 'label'], #{SLICE_LIMIT})"
    end

    # Rows of [lon, lat, height, label], lowest lat first.
    def slice(lon:, lat:, name: NAME)
      read_rows(slice_sql(lon: lon, lat: lat, name: name))
        .map { |x, y, height, label| [ x.to_i, y.to_i, height.to_f, label.to_s ] }
        .sort_by { |x, y, _height, _label| [ y, x ] }
    end

    # One reducer over `height`, grouped by `by` (lat or lon), inside a window.
    def band_sql(by:, reducer:, lon:, lat:, name: NAME)
      raise ArgumentError, "unknown band: #{by.inspect}" unless BANDS.include?(by)
      raise ArgumentError, "unknown reducer: #{reducer.inspect}" unless REDUCERS.include?(reducer)

      "SELECT * FROM ARRAY_AGG('#{array_name(name)}', 'height', '#{reducer}', '#{by}', '#{window_sql(lon, lat)}')"
    end

    # Three ARRAY_AGG calls, one each for count, mean and max, merged by band.
    def band_stats(by:, lon:, lat:, name: NAME)
      counts, means, maxes = %w[count mean max].map do |reducer|
        read_rows(band_sql(by: by, reducer: reducer, lon: lon, lat: lat, name: name))
          .to_h { |group, result| [ group.to_i, result.to_f ] }
      end
      counts.keys.sort.map do |band|
        { band: band, count: counts[band].to_i, mean: means.fetch(band), max: maxes.fetch(band) }
      end
    end

    def count_sql(name = NAME)
      "SELECT * FROM ARRAY_AGG('#{array_name(name)}', 'height', 'count')"
    end

    def cell_count(name: NAME)
      read_rows(count_sql(name)).dig(0, 0).to_i
    end

    # The label of a height: the highest label whose floor the height reaches.
    def label_for(height)
      LABEL_FLOORS.reverse_each.find { |_label, floor| height >= floor }.first
    end

    # One colour band per label as { name:, from:, to: }. Each `to` stops
    # 0.0001 below the next floor, so no height with 3 decimals falls between
    # two bands.
    def height_ranges
      floors = LABEL_FLOORS.to_a
      floors.each_with_index.map do |(label, floor), i|
        upper = floors[i + 1]
        { name: label, from: floor, to: upper ? upper.last - 0.0001 : HEIGHT_RANGE.end }
      end
    end

    # About 190 deterministic cells shaped as terrain. A ridge line snakes
    # across the grid and the height falls away from it. The survey walks
    # every fourth lon across the whole ridge and follows the crest on the
    # lons between, so the plains stay blank. Column lon 29 is never seeded:
    # the tests own it.
    def seed_cells
      (0...(SIZE - 1)).flat_map do |lon|
        crest = 15 + (7 * Math.sin(lon * 0.22))
        lats  = lon % 4 == 0 ? DOMAIN.select { |lat| (lat - crest).abs <= 8 } : ((crest.round - 1)..(crest.round + 1)).to_a
        lats.map do |lat|
          wobble = (((lon * 7) + (lat * 13)) % 9 - 4) * 0.6
          height = (12 + (110 * Math.exp(-(((lat - crest) / 4.5)**2))) + wobble).round(1)
          [ lon, lat, height, label_for(height) ]
        end
      end
    end

    # Upsert makes a second run overwrite the same cells. No DDL: the
    # migration creates the array.
    def seed!(name: NAME)
      upsert_cells(seed_cells, name: name)
    end

    private

    def connection
      ActiveRecord::Base.connection
    end

    # Reads skip the query cache. A write goes through `execute`, and a
    # repeat read after it can otherwise answer from the cache.
    def read_rows(sql)
      connection.uncached { connection.select_rows(sql) }
    end

    # The name goes into the SQL text, so it is a lowercase identifier.
    def array_name(name)
      raise ArgumentError, "invalid array name: #{name.inspect}" unless name.to_s.match?(/\A[a-z][a-z0-9_]*\z/)

      name
    end

    def window_sql(lon, lat)
      "{lon: [#{Integer(lon.min)}, #{Integer(lon.max)}], lat: [#{Integer(lat.min)}, #{Integer(lat.max)}]}"
    end

    def cell_sql(lon, lat, height, label)
      raise ArgumentError, "unknown label: #{label.inspect}" unless LABELS.include?(label)

      "COORDS (#{Integer(lon)}, #{Integer(lat)}) VALUES (#{height_sql(height)}, #{connection.quote(label)})"
    end

    def height_sql(height)
      value = Float(height)
      raise ArgumentError, "height out of range: #{height.inspect}" unless HEIGHT_RANGE.cover?(value)

      value.round(3).to_s
    end
  end
end
