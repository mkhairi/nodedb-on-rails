import { Controller } from "@hotwired/stimulus"
import { loadScript } from "helpers/load_script"

// The view of a radius map, kept across the form submit that a click sends.
let kept = null

// A light or dark grey basemap per theme, after mapcn. mapcn draws CARTO
// Positron and Dark Matter, which need an API key. Esri's grey canvas
// looks the same and needs none. It has no map data past zoom 16.
const mode = () => document.documentElement.classList.contains("dark") ? "Dark" : "Light"
const tiles = () => L.tileLayer(`https://server.arcgisonline.com/ArcGIS/rest/services/Canvas/World_${mode()}_Gray_Base/MapServer/tile/{z}/{y}/{x}`, {
  maxZoom: 16,
  attribution: 'Tiles &copy; Esri &mdash; Esri, HERE, Garmin, &copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors, and the GIS user community'
})
// A site as a dot. The CSS draws it on the inner span.
const dot = (kind = "") => L.divIcon({ className: `map-dot ${kind}`, html: "<span></span>", iconSize: kind ? [20, 20] : [16, 16], popupAnchor: [0, -10] })

// A map of the sites, a radius map, or a picker for a new site.
export default class extends Controller {
  static values = { points: Array, origin: Array, meters: Number, focus: String, pick: Boolean, library: String }

  async connect() {
    this.aborter = new AbortController()
    const { signal } = this.aborter
    this.element.replaceChildren() // a cached page can bring old tiles
    await loadScript(this.libraryValue)
    if (signal.aborted) return // the page went while the library loaded

    this.map = L.map(this.element, { zoomControl: false })
    L.control.zoom({ position: "topright" }).addTo(this.map)
    this.tiles = tiles().addTo(this.map)
    const show = this.pickValue ? this.pick(signal) : this.sites()
    // A kept view fits a radius map with the same radius only.
    const view = this.hasMetersValue && kept?.meters === this.metersValue ? kept : null
    kept = null

    // The divider moves the edge of the map, and a hidden pane has no size.
    let fitted = false
    this.resize = new ResizeObserver(() => {
      if (!this.element.offsetWidth) return
      this.map.invalidateSize()
      if (fitted) return
      fitted = true
      view ? this.map.setView(view.center, view.zoom) : show()
    })
    this.resize.observe(this.element)
  }

  // A theme change swaps the basemap. The shapes take their colours from CSS.
  theme() {
    if (!this.map) return // a theme change while the library loads
    this.tiles.remove()
    this.tiles = tiles().addTo(this.map)
  }

  disconnect() {
    this.aborter.abort()
    clearTimeout(this.click)
    this.resize?.disconnect()
    this.map?.remove()
    this.map = this.resize = this.tiles = null
  }

  // Every site as a marker with a popup that links to the site. The open site
  // stands out, and a ring marks the point of the nearest query.
  sites() {
    const map = this.map, points = this.pointsValue, origin = this.hasOriginValue ? this.originValue : null
    let focus
    const markers = points.map((point) => {
      // The map repeats the world. Take the copy of the site nearest to the center.
      if (this.hasMetersValue) point.lon += 360 * Math.round((origin[1] - point.lon) / 360)
      const link = document.createElement("a")
      link.href = `/locations/${encodeURIComponent(point.id)}`
      link.textContent = point.name || "(unnamed)" // text: a name is not markup
      const opacity = this.focusValue && point.id !== this.focusValue ? 0.5 : 1
      const icon = dot(point.id === this.focusValue ? "map-dot-focus" : "")
      const marker = L.marker([point.lat, point.lon], { icon, title: point.name || "site", opacity }).addTo(map).bindPopup(link)
      if (point.id === this.focusValue) focus = marker
      return marker
    })
    if (origin) {
      markers.push(L.circleMarker(origin, { radius: 8, className: "map-origin", bubblingMouseEvents: false })
        .addTo(map).bindTooltip(this.hasMetersValue ? "Center" : "User"))
    }
    const ring = this.hasMetersValue && this.radius(points)
    return () => {
      if (ring) { // a circle has no bounds before the map has a view
        map.setView(ring.getLatLng(), 2)
        map.fitBounds(ring.getBounds(), { padding: [20, 20], maxZoom: 12, animate: false })
      } else if (focus) map.setView(focus.getLatLng(), 5)
      else if (markers.length) map.fitBounds(L.featureGroup(markers).getBounds(), { padding: [30, 30], maxZoom: 6 })
      else map.setView([20, 0], 2)
    }
  }

  // The service radius and a line to each site in it. A click submits the
  // form with a new center, and the next map keeps the view of this one. A
  // double click zooms, so a click waits for it.
  radius(points) {
    const map = this.map, center = this.originValue
    points.forEach((point) => {
      L.polyline([center, [point.lat, point.lon]], { className: "map-line", weight: 1, dashArray: "4 4", interactive: false }).addTo(map)
    })
    map.on("click", (event) => {
      clearTimeout(this.click)
      this.click = setTimeout(() => this.move(event.latlng), 250)
    })
    map.on("dblclick", () => clearTimeout(this.click))
    return L.circle(center, { radius: this.metersValue, className: "map-zone", weight: 1.5, dashArray: "4 4", fillOpacity: 0.08, interactive: false }).addTo(map)
  }

  move(clicked) {
    const form = document.getElementById("radius-form"), at = clicked.wrap(), view = this.map.getCenter()
    form.elements.lat.value = at.lat.toFixed(6)
    form.elements.lon.value = at.lng.toFixed(6)
    if (form.checkValidity()) {
      // A click on another copy of the world moves the view back with it.
      kept = { center: [view.lat, view.lng + at.lng - clicked.lng], zoom: this.map.getZoom(), meters: this.metersValue }
      form.dataset.turboAction = "replace" // Back leaves the map, and does not undo a click
    }
    form.requestSubmit()
  }

  // One marker that writes its place into the form, and follows it.
  pick(signal) {
    const map = this.map, form = document.getElementById("location-form")
    const lat = form.elements["location[lat]"], lon = form.elements["location[lon]"]
    const marker = L.marker([+lat.value, +lon.value], { draggable: true, icon: dot("map-dot-focus"), title: "new site" }).addTo(map)
    const write = (at) => {
      at = at.wrap()
      marker.setLatLng(at)
      lat.value = at.lat.toFixed(6)
      lon.value = at.lng.toFixed(6)
    }
    marker.on("dragend", () => write(marker.getLatLng()))
    map.on("click", (event) => write(event.latlng))
    form.addEventListener("change", () => {
      if (!lat.value || !lon.value) return
      marker.setLatLng([+lat.value, +lon.value])
      map.panTo(marker.getLatLng())
    }, { signal })
    return () => map.setView(marker.getLatLng(), 4)
  }
}
