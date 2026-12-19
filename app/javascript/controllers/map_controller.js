import { Controller } from "@hotwired/stimulus"

// The view of a radius map, kept across the form submit that a click sends.
let kept = null

// OpenFreeMap Positron or Dark, the vector basemaps nearest to the CARTO
// pair that mapcn draws. They need no key.
const styleUrl = () => `https://tiles.openfreemap.org/styles/${document.documentElement.classList.contains("dark") ? "dark" : "positron"}`

// The map canvas takes no CSS variables. Paint one pixel in the theme
// colour and read it back as rgb.
function themeColor(name) {
  const context = document.createElement("canvas").getContext("2d", { willReadFrequently: true })
  context.fillStyle = getComputedStyle(document.documentElement).getPropertyValue(name)
  context.fillRect(0, 0, 1, 1)
  const [r, g, b] = context.getImageData(0, 0, 1, 1).data
  return `rgb(${r}, ${g}, ${b})`
}

// MapLibre throws on a latitude past a pole, and the model stores any number.
const latitude = (value) => Math.max(-90, Math.min(90, value))

// A site as a dot. The CSS draws it on the inner span.
function dot(kind, name) {
  const element = document.createElement("div")
  element.className = `map-dot ${kind}`
  element.title = name
  element.setAttribute("aria-label", name)
  element.append(document.createElement("span"))
  return element
}

// The radius edge as 65 points, each `meters` along the sphere from the
// center. Longitudes stay continuous, so an edge across 180 stays whole.
// Without a pole inside, the edge is a closed ring and the fill is the
// ring. With one pole inside, the edge sweeps once around the globe, and
// the fill closes along the pole. With both poles inside, there is no zone.
function zone([lat, lon], meters) {
  const rad = Math.PI / 180, d = meters / 6371008.8, φ = lat * rad
  const north = lat + d / rad >= 90, south = lat - d / rad <= -90
  if (north && south) return null
  let last
  const edge = Array.from({ length: 65 }, (_, i) => {
    const θ = (i % 64) / 32 * Math.PI
    const φ2 = Math.asin(Math.sin(φ) * Math.cos(d) + Math.cos(φ) * Math.sin(d) * Math.cos(θ))
    let λ = Math.atan2(Math.sin(θ) * Math.sin(d) * Math.cos(φ), Math.cos(d) - Math.sin(φ) * Math.sin(φ2)) / rad
    if (last !== undefined) λ += 360 * Math.round((last - λ) / 360)
    last = λ
    return [lon + λ, φ2 / rad]
  })
  if (!north && !south) return { edge, fill: edge }
  const pole = north ? 90 : -90
  return { edge, fill: [...edge, [edge[64][0], pole], [edge[0][0], pole], edge[0]] }
}

// A map of the sites, a radius map, or a picker for a new site.
export default class extends Controller {
  static values = { points: Array, origin: Array, meters: Number, focus: String, pick: Boolean, library: String, worker: String }

  async connect() {
    this.aborter = new AbortController()
    const { signal } = this.aborter
    this.element.replaceChildren() // a cached page can bring an old canvas
    this.zone = this.fill = null
    this.lines = []
    const maplibregl = await import(this.libraryValue)
    if (signal.aborted) return // the page went while the library loaded
    // MapLibre finds its worker by its own file name, which the digest changes.
    maplibregl.setWorkerUrl(this.workerValue)
    this.maplibregl = maplibregl

    this.styleUrl = styleUrl()
    this.map = new maplibregl.Map({ container: this.element, style: this.styleUrl, center: [0, 20], zoom: 1, attributionControl: { compact: false } })
    this.map.addControl(new maplibregl.NavigationControl({ showCompass: false }), "top-right")
    this.map.on("style.load", () => this.draw())
    const show = this.pickValue ? this.pick(signal) : this.sites()
    // A kept view fits a radius map with the same radius only.
    const view = this.hasMetersValue && kept?.meters === this.metersValue ? kept : null
    kept = null

    // The divider moves the edge of the map, and a hidden pane has no size.
    let fitted = false
    this.resize = new ResizeObserver(() => {
      if (!this.element.offsetWidth) return
      this.map.resize()
      if (fitted) return
      fitted = true
      view ? this.map.jumpTo({ center: view.center, zoom: view.zoom }) : show()
    })
    this.resize.observe(this.element)
  }

  disconnect() {
    this.aborter.abort()
    clearTimeout(this.click)
    this.resize?.disconnect()
    this.map?.remove() // frees the WebGL context
    this.map = this.resize = null
  }

  // A theme change loads the other style. The zone and the lines live in the
  // style, so the style.load event draws them again in the new colours.
  theme() {
    if (!this.map) return // a theme change while the library loads
    this.styleUrl = styleUrl()
    this.map.setStyle(this.styleUrl, { diff: false })
  }

  draw() {
    if (this.map.getSource("zone") || this.map.getSource("lines")) return // a restored style brings them
    const map = this.map, line = themeColor("--foreground"), muted = themeColor("--muted-foreground")
    if (this.zone) {
      // The edge draws apart from the fill, so a fill closed along a pole shows no seam.
      map.addSource("zone", { type: "geojson", data: { type: "Feature", properties: {}, geometry: { type: "Polygon", coordinates: [this.fill] } } })
      map.addSource("zone-edge", { type: "geojson", data: { type: "Feature", properties: {}, geometry: { type: "LineString", coordinates: this.zone } } })
      map.addLayer({ id: "zone-fill", type: "fill", source: "zone", paint: { "fill-color": line, "fill-opacity": 0.08 } })
      map.addLayer({ id: "zone-line", type: "line", source: "zone-edge", paint: { "line-color": line, "line-width": 1.5, "line-dasharray": [2, 2] } })
    }
    if (this.lines.length) {
      map.addSource("lines", { type: "geojson", data: { type: "Feature", properties: {}, geometry: { type: "MultiLineString", coordinates: this.lines } } })
      map.addLayer({ id: "lines", type: "line", source: "lines", paint: { "line-color": muted, "line-width": 1, "line-dasharray": [4, 4] } })
    }
  }

  // Every site as a dot with a popup that links to the site. The open site
  // stands out, and a dot marks the point of the nearest query.
  sites() {
    const { Marker, Popup, LngLatBounds } = this.maplibregl
    const map = this.map, points = this.pointsValue, origin = this.hasOriginValue ? this.originValue : null
    const box = (spots) => spots.reduce((bounds, spot) => bounds.extend(spot), new LngLatBounds(spots[0], spots[0]))
    let focus
    const spots = []
    // The origin goes in first, so the site dots draw on top of it.
    if (origin) {
      const element = document.createElement("div")
      element.className = "map-origin"
      element.title = this.hasMetersValue ? "Center" : "User"
      element.setAttribute("role", "img")
      element.setAttribute("aria-label", element.title)
      new Marker({ element }).setLngLat([origin[1], origin[0]]).addTo(map)
      spots.push([origin[1], origin[0]])
    }
    spots.push(...points.map((point) => {
      // The map repeats the world. Take the copy of the site nearest to the center.
      if (this.hasMetersValue) point.lon += 360 * Math.round((origin[1] - point.lon) / 360)
      point.lat = latitude(point.lat)
      const link = document.createElement("a")
      link.href = `/locations/${encodeURIComponent(point.id)}`
      link.textContent = point.name || "(unnamed)" // text: a name is not markup
      const open = point.id === this.focusValue
      // MapLibre sets a marker's opacity only once it is in view, so a class dims it.
      const element = dot(open ? "map-dot-focus" : this.focusValue ? "map-dot-dim" : "", point.name || "site")
      element.setAttribute("role", "button")
      new Marker({ element })
        .setLngLat([point.lon, point.lat]).setPopup(new Popup({ offset: 14 }).setDOMContent(link)).addTo(map)
      if (open) focus = [point.lon, point.lat]
      return [point.lon, point.lat]
    }))
    if (this.hasMetersValue) this.radius(points)
    return () => {
      if (this.zone) map.fitBounds(box(this.zone), { padding: 20, maxZoom: 11, animate: false })
      else if (focus) map.jumpTo({ center: focus, zoom: 4 })
      else if (spots.length) map.fitBounds(box(spots), { padding: 30, maxZoom: 5, animate: false })
      else map.jumpTo({ center: [0, 20], zoom: 1 })
    }
  }

  // The service radius and a line to each site in it. A click submits the
  // form with a new center, and the next map keeps the view of this one. A
  // double click zooms, so a click waits for it.
  radius(points) {
    const map = this.map, [lat, lon] = this.originValue
    const radius = zone(this.originValue, this.metersValue)
    this.zone = radius?.edge ?? null
    this.fill = radius?.fill ?? null
    this.lines = points.map((point) => [[lon, lat], [point.lon, point.lat]])
    map.on("click", (event) => {
      // A click on a site opens its popup and leaves the center.
      if (event.originalEvent.target.closest(".maplibregl-marker, .maplibregl-popup")) return
      clearTimeout(this.click)
      this.click = setTimeout(() => this.move(event.lngLat), 250)
    })
    map.on("dblclick", () => clearTimeout(this.click))
  }

  move(clicked) {
    const form = document.getElementById("radius-form"), at = clicked.wrap(), view = this.map.getCenter()
    form.elements.lat.value = at.lat.toFixed(6)
    form.elements.lon.value = at.lng.toFixed(6)
    if (form.checkValidity()) {
      // A click on another copy of the world moves the view back with it.
      kept = { center: [view.lng + at.lng - clicked.lng, view.lat], zoom: this.map.getZoom(), meters: this.metersValue }
      form.dataset.turboAction = "replace" // Back leaves the map, and does not undo a click
    }
    form.requestSubmit()
  }

  // One dot that writes its place into the form, and follows it.
  pick(signal) {
    const map = this.map, form = document.getElementById("location-form")
    const lat = form.elements["location[lat]"], lon = form.elements["location[lon]"]
    const element = dot("map-dot-focus", "new site")
    element.setAttribute("role", "img")
    const marker = new this.maplibregl.Marker({ element, draggable: true })
      .setLngLat([+lon.value, latitude(+lat.value)]).addTo(map)
    const write = (at) => {
      at = at.wrap()
      marker.setLngLat(at)
      lat.value = at.lat.toFixed(6)
      lon.value = at.lng.toFixed(6)
    }
    marker.on("dragend", () => write(marker.getLngLat()))
    map.on("click", (event) => {
      if (!event.originalEvent.target.closest(".maplibregl-marker")) write(event.lngLat) // a click on the dot is no move
    })
    form.addEventListener("change", () => {
      if (!lat.value || !lon.value || Math.abs(+lat.value) > 90) return
      marker.setLngLat([+lon.value, +lat.value])
      map.panTo(marker.getLngLat())
    }, { signal })
    return () => map.jumpTo({ center: marker.getLngLat(), zoom: 3 })
  }
}
