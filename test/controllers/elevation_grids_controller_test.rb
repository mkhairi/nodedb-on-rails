require "test_helper"

# Array engine page. NodeDB runs ARRAY_SLICE and ARRAY_AGG. Column lon 29 is
# reserved for these tests: db/seeds.rb never writes it, so a test can write
# and remove cells there without touching the demo terrain. The model tests
# use throwaway arrays that they drop.
class ElevationGridsControllerTest < ActionDispatch::IntegrationTest
  DOMAIN = ElevationGrid::DOMAIN

  setup do
    @touched = []
    skip_if_daemon_down!
  end

  # Removes the lon 29 cells that a test wrote.
  teardown do
    @touched.each { |lon, lat| ElevationGrid.delete_cell(lon, lat) rescue nil }
  end

  test "GET /elevation_grids shows the lat rows beside the use case with its heatmap" do
    get elevation_grids_path
    assert_split detail: /Use case/
    assert_select "#use-case pre code", count: 3
    assert_includes response.body, CGI.escapeHTML(ElevationGrid.slice_sql(lon: DOMAIN, lat: DOMAIN))
    assert_includes response.body, CGI.escapeHTML(ElevationGrid.band_sql(by: "lat", reducer: "mean", lon: DOMAIN, lat: DOMAIN))
    assert_includes response.body, CGI.escapeHTML(ElevationGrid.count_sql)
    assert_select "#heatmap-chart[data-heatmap-series-value]"
    assert_select "#window form"
    assert_select "#bands"
    assert_select "#sidebar a[aria-current=page]", count: 1, text: /Array/
  end

  test "the list holds all 30 lat rows, highest first, each with its own count" do
    @touched << [ 29, 4 ]
    ElevationGrid.upsert_cells([ [ 29, 4, 33.3, "plain" ] ])

    get elevation_grids_path
    links = css_select("#list-pane > div a[data-turbo-frame=detail]").map { |a| a["href"] }
    assert_equal DOMAIN.to_a.reverse.map { |lat| elevation_grid_path(lat) }, links
    count = ElevationGrid.band_stats(by: "lat", lon: DOMAIN, lat: 4..4).first[:count]
    assert_select row(elevation_grid_path(4)), text: /\b#{count} cells? · mean/
    assert_select "#{row(elevation_grid_path(4))} svg rect[x='29']", 1
    assert_select "#list-pane .query-line code", text: /ARRAY_AGG\('elevation', 'height', 'mean', 'lat'/
  end

  test "the window form and band links of the use case pane keep it open" do
    get elevation_grids_path(pane: "about")
    assert_select "#window form input[name=pane][value=about]", 1
    assert_select "#bands a[href*='pane=about']", 2
  end

  test "a lat row opens in the pane with its profile and a Remove per cell" do
    @touched << [ 29, 4 ]
    ElevationGrid.upsert_cells([ [ 29, 4, 33.3, "plain" ] ])

    get elevation_grid_path(4)
    assert_split detail: /lat 4/
    assert_select "#{row(elevation_grid_path(4))}[aria-current=page]", 1
    assert_select "#detail [data-open]"
    assert_select "#profile svg[role=img] rect", ElevationGrid.slice(lon: DOMAIN, lat: 4..4).size
    assert_select "#cells tbody tr", text: /33\.3/ do
      assert_select "form[action$='/elevation_grids/cell'][data-turbo-frame=_top] input[name=lon][value='29']"
      assert_select "form input[name=lat][value='4']"
      assert_select "a[href='#{new_elevation_grid_path(lon: 29, lat: 4, height: 33.3, label: "plain")}']"
    end
    assert_select "#detail .query-line code", text: ElevationGrid.slice_sql(lon: DOMAIN, lat: 4..4)
  end

  test "a lat outside the grid shows the missing pane" do
    [ "30", "-1", "abc", "010", "+4", "-0", "1.5" ].each do |id|
      get "/elevation_grids/#{id}"
      assert_response :not_found
      assert_split detail: /No row has this id/
    end
  end

  test "the survey form opens in the pane, filled from the row, and closes back to it" do
    get new_elevation_grid_path(lat: 4)
    assert_split detail: /Survey a cell/
    assert_select "#detail form[data-turbo-frame=_top] input[name=lat][value='4']"
    assert_select "#detail select[name=label] option", ElevationGrid::LABELS.size
    assert_select "#detail a", text: "Cancel" do |links| assert_equal elevation_grid_path(4), links.first["href"] end

    get new_elevation_grid_path
    assert_select "#detail a", text: "Cancel" do |links| assert_equal elevation_grids_path, links.first["href"] end
  end

  test "an empty lat row reads as such in the list and its pane" do
    empty = DOMAIN.find { |lat| ElevationGrid.slice(lon: DOMAIN, lat: lat..lat).empty? }
    assert empty, "the grid holds no empty lat row"

    get elevation_grid_path(empty)
    assert_split detail: /No cells on this row yet/
    assert_select row(elevation_grid_path(empty)), text: /No cells/
    refute_select "#profile"
    # The toolbar link carries no lat: the toolbar stays put while the pane swaps.
    assert_select "a[data-turbo-frame=detail][href='#{new_elevation_grid_path}']", 1
  end

  test "a narrowed window shows its slice SQL and keeps every point inside it" do
    # The window holds a cell this test writes in the reserved column, so the
    # series has a real point whether or not the demo terrain is seeded.
    @touched << [ 29, 4 ]
    ElevationGrid.upsert_cells([ [ 29, 4, 33.3, "plain" ] ])

    get elevation_grids_path, params: { lon_min: "28", lon_max: "29", lat_min: "3", lat_max: "6" }
    assert_response :success
    assert_includes response.body, CGI.escapeHTML(ElevationGrid.slice_sql(lon: 28..29, lat: 3..6))
    assert_select "#window input[name=lon_min][value='28']"
    assert_select "#window input[name=lat_max][value='6']"

    series = JSON.parse(css_select("#heatmap-chart").first["data-heatmap-series-value"])
    assert_equal %w[3 4 5 6], series.map { |row| row["name"] }
    series.each { |row| assert_equal [ 28, 29 ], row["data"].map { |point| point["x"] } }

    drawn = series.flat_map do |row|
      row["data"].filter_map { |point| [ point["x"], row["name"].to_i, point["y"] ] if point["y"] }
    end
    assert_includes drawn, [ 29, 4, 33.3 ]
    expected = ElevationGrid.slice(lon: 28..29, lat: 3..6).map { |lon, lat, height, _label| [ lon, lat, height ] }
    assert_equal expected.sort, drawn.sort
  end

  test "bad bounds answer 200 and clamp into the grid" do
    get elevation_grids_path, params: { lon_min: "abc", lon_max: "99", lat_min: "20", lat_max: "5" }
    assert_response :success
    assert_includes response.body, CGI.escapeHTML(ElevationGrid.slice_sql(lon: DOMAIN, lat: 5..20))

    get elevation_grids_path, params: { lon_min: "-4", lon_max: "9' OR 'zzq'='zzq", lat_min: "010", lat_max: "0x1F" }
    assert_response :success
    assert_includes response.body, CGI.escapeHTML(ElevationGrid.slice_sql(lon: DOMAIN, lat: 10..29))
    refute_includes response.body, "zzq"
  end

  test "an unknown band reads as lat and band=lon changes the aggregate SQL" do
    get elevation_grids_path, params: { band: "lat' OR '1'='1" }
    assert_response :success
    assert_includes response.body, CGI.escapeHTML(ElevationGrid.band_sql(by: "lat", reducer: "mean", lon: DOMAIN, lat: DOMAIN))
    assert_select "#bands a.btn[data-variant=secondary]", count: 1, text: /latitude/i

    # The window keeps its bounds across the toggle links.
    get elevation_grids_path, params: { band: "lon", lon_min: "4" }
    assert_response :success
    assert_includes response.body, CGI.escapeHTML(ElevationGrid.band_sql(by: "lon", reducer: "mean", lon: 4..29, lat: DOMAIN))
    assert_select "#bands a.btn[data-variant=secondary]", count: 1, text: /longitude/i
    assert_select "#bands a.btn[href*='lon_min=4']", count: 2
  end

  test "POST /elevation_grids upserts a cell into its row pane and DELETE removes it" do
    @touched << [ 29, 3 ]
    post elevation_grids_path, params: { lon: "29", lat: "3", height: "42.5", label: "ridge" }
    assert_redirected_to elevation_grid_path(3)
    follow_redirect!
    assert_match(/Surveyed lon 29, lat 3/, flash[:notice].to_s)
    assert_select "#cells tbody tr", text: /42\.5/
    assert_equal [ [ 29, 3, 42.5, "ridge" ] ], ElevationGrid.slice(lon: 29..29, lat: DOMAIN)

    # The same coordinates again overwrite the cell, so the count holds.
    post elevation_grids_path, params: { lon: "29", lat: "3", height: "50", label: "slope" }
    assert_redirected_to elevation_grid_path(3)
    assert_equal [ [ 29, 3, 50.0, "slope" ] ], ElevationGrid.slice(lon: 29..29, lat: DOMAIN)

    delete cell_elevation_grids_path, params: { lon: "29", lat: "3" }
    assert_redirected_to elevation_grid_path(3)
    assert_response :see_other
    follow_redirect!
    assert_match(/No cell remains/, flash[:notice].to_s)
    assert_empty ElevationGrid.slice(lon: 29..29, lat: DOMAIN)
  end

  test "invalid input writes nothing and returns to the form with the values kept" do
    before = ElevationGrid.slice(lon: 29..29, lat: DOMAIN)
    total  = ElevationGrid.cell_count
    # Teardown removes a stray write here, unless the cell existed before.
    @touched << [ 29, 3 ] unless before.any? { |lon, lat, *| lon == 29 && lat == 3 }
    bad = [
      [ { lon: "30", lat: "3", height: "1.0", label: "ridge" },    /Lon must/ ],
      [ { lon: "29", lat: "-1", height: "1.0", label: "ridge" },   /Lat must/ ],
      [ { lon: "29", lat: "3", height: "tall", label: "ridge" },   /Height must/ ],
      [ { lon: "29", lat: "3", height: "1.0", label: "mountain" }, /Label must/ ]
    ]
    bad.each do |params, pattern|
      post elevation_grids_path, params: params
      assert_redirected_to new_elevation_grid_path(params)
      follow_redirect!
      assert_match pattern, flash[:alert].to_s
      assert_select "#detail input[name=lon][value='#{params[:lon]}']"
      assert_select "#detail input[name=height][value='#{params[:height]}']"
      assert_select "#detail select[name=label] option[selected]", text: params[:label], count: ElevationGrid::LABELS.include?(params[:label]) ? 1 : 0
    end

    delete cell_elevation_grids_path, params: { lon: "x", lat: "3" }
    assert_redirected_to elevation_grids_path
    follow_redirect!
    assert_match(/Lon and lat must/, flash[:alert].to_s)

    assert_equal before, ElevationGrid.slice(lon: 29..29, lat: DOMAIN)
    assert_equal total, ElevationGrid.cell_count
  end

  test "the model reads a window, counts cells and aggregates by band on a throwaway array" do
    name = "test_arr_#{SecureRandom.hex(4)}"
    ElevationGrid.create!(name: name)
    ElevationGrid.upsert_cells([ [ 1, 2, 10.5, "ridge" ], [ 1, 3, 20.0, "slope" ], [ 4, 3, 30.0, "plain" ] ], name: name)

    assert_equal 3, ElevationGrid.cell_count(name: name)
    assert_equal [ [ 1, 2, 10.5, "ridge" ], [ 1, 3, 20.0, "slope" ] ],
                 ElevationGrid.slice(lon: 0..2, lat: DOMAIN, name: name)

    by_lat = ElevationGrid.band_stats(by: "lat", lon: DOMAIN, lat: DOMAIN, name: name)
    assert_equal [ 2, 3 ], by_lat.map { |row| row[:band] }
    assert_equal [ 1, 2 ], by_lat.map { |row| row[:count] }
    assert_in_delta 10.5, by_lat[0][:mean], 0.001
    assert_in_delta 25.0, by_lat[1][:mean], 0.001
    assert_in_delta 30.0, by_lat[1][:max], 0.001

    # The window narrows the aggregate: lat 3 loses the cell at lon 4.
    narrowed = ElevationGrid.band_stats(by: "lat", lon: 0..2, lat: DOMAIN, name: name)
    assert_in_delta 20.0, narrowed.find { |row| row[:band] == 3 }[:mean], 0.001

    by_lon = ElevationGrid.band_stats(by: "lon", lon: DOMAIN, lat: DOMAIN, name: name)
    assert_equal [ 1, 4 ], by_lon.map { |row| row[:band] }
    assert_in_delta 15.25, by_lon[0][:mean], 0.001
  ensure
    ElevationGrid.drop!(name: name) rescue nil
  end

  test "DROP COLLECTION leaves an array in place and DROP ARRAY removes it" do
    conn = ActiveRecord::Base.connection
    name = "test_arr_#{SecureRandom.hex(4)}"
    ElevationGrid.create!(name: name)
    assert_includes conn.collections, name

    conn.execute("DROP COLLECTION IF EXISTS #{name}")
    assert_includes conn.collections, name

    ElevationGrid.drop!(name: name)
    refute_includes conn.collections, name
  ensure
    ElevationGrid.drop!(name: name) rescue nil
  end

  # bin/setup skips a migration whose error message matches /already exists/.
  test "a second CREATE ARRAY raises the already exists error" do
    name = "test_arr_#{SecureRandom.hex(4)}"
    ElevationGrid.create!(name: name)
    error = assert_raises(ActiveRecord::StatementInvalid) { ElevationGrid.create!(name: name) }
    assert_match(/already exists/i, error.message)
  ensure
    ElevationGrid.drop!(name: name) rescue nil
  end
end
