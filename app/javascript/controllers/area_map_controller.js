import { Controller } from "@hotwired/stimulus"

// The OpenFreeMap basemap for the theme, as the map controller loads it.
const styleUrl = () => `https://tiles.openfreemap.org/styles/${document.documentElement.classList.contains("dark") ? "dark" : "positron"}`
const dark = () => document.documentElement.classList.contains("dark")

// The map canvas takes no CSS variables. Paint one pixel in the theme
// colour and read it back as rgb.
function themeColor(name) {
  const context = document.createElement("canvas").getContext("2d", { willReadFrequently: true })
  context.fillStyle = getComputedStyle(document.documentElement).getPropertyValue(name)
  context.fillRect(0, 0, 1, 1)
  const [r, g, b] = context.getImageData(0, 0, 1, 1).data
  return `rgb(${r}, ${g}, ${b})`
}

// The H3 heat layer, the searched area and the pickups inside it. A click
// adds a corner to the draft area, and Search sends the draft as ?area=.
export default class extends Controller {
  static targets = ["canvas", "area", "search", "hint"]
  static values = { hexes: Array, ring: Array, inside: Array, ramp: Object, library: String, worker: String }

  async connect() {
    this.aborter = new AbortController()
    const { signal } = this.aborter
    this.canvasTarget.replaceChildren() // a cached page can bring an old canvas
    this.draft = []
    this.update() // a cached page can bring an old hint and an enabled Search
    const maplibregl = await import(this.libraryValue)
    if (signal.aborted) return // the page went while the library loaded
    maplibregl.setWorkerUrl(this.workerValue)
    this.maplibregl = maplibregl

    this.map = new maplibregl.Map({ container: this.canvasTarget, style: styleUrl(), center: [-73.97, 40.75], zoom: 11, attributionControl: { compact: false } })
    this.map.addControl(new maplibregl.NavigationControl({ showCompass: false }), "top-right")
    this.map.doubleClickZoom.disable() // a double click adds one corner, not a zoom
    this.map.getCanvas().style.cursor = "crosshair" // every click adds a corner
    this.map.on("style.load", () => this.draw())
    this.map.on("click", (event) => this.add(event.lngLat))
    this.popup = new maplibregl.Popup({ closeButton: false, closeOnClick: false, offset: 8 })
    this.map.on("mousemove", "hexes-fill", (event) => this.hover(event))
    this.map.on("mouseleave", "hexes-fill", () => this.popup.remove())

    // A hidden pane has no size, so the first fit waits for one.
    let fitted = false
    this.resize = new ResizeObserver(() => {
      if (!this.canvasTarget.offsetWidth) return
      this.map.resize()
      if (!fitted) { fitted = true; this.fit() }
    })
    this.resize.observe(this.canvasTarget)
  }

  disconnect() {
    this.aborter.abort()
    this.resize?.disconnect()
    this.map?.remove() // frees the WebGL context
    this.map = this.resize = null
  }

  // A theme change loads the other basemap. The layers live in the style,
  // so style.load draws them again in the new ramp.
  theme() {
    this.map?.setStyle(styleUrl(), { diff: false })
  }

  fit() {
    const corners = this.ringValue.length ? this.ringValue : this.hexesValue.flatMap((hex) => hex.ring)
    if (!corners.length) return
    const bounds = corners.reduce((box, corner) => box.extend(corner), new this.maplibregl.LngLatBounds(corners[0], corners[0]))
    this.map.fitBounds(bounds, { padding: 24, maxZoom: 14, animate: false })
  }

  draw() {
    if (this.map.getSource("hexes")) return // a restored style brings them
    const map = this.map, surface = themeColor("--background"), ink = themeColor("--foreground")
    const ramp = this.rampValue[dark() ? "dark" : "light"]
    const top = Math.max(...this.hexesValue.map((hex) => hex.count), 1)
    // One stop per ramp step, spread from 1 pickup to the busiest cell.
    const fill = top > 1
      ? ["interpolate", ["linear"], ["get", "count"], ...ramp.flatMap((color, i) => [1 + (top - 1) * i / (ramp.length - 1), color])]
      : ramp[0]
    map.addSource("hexes", { type: "geojson", data: { type: "FeatureCollection", features: this.hexesValue.map((hex) => ({
      type: "Feature", properties: { count: hex.count, fare: hex.avg_fare }, geometry: { type: "Polygon", coordinates: [hex.ring] }
    })) } })
    map.addLayer({ id: "hexes-fill", type: "fill", source: "hexes", paint: { "fill-color": fill, "fill-opacity": 0.72 } })
    // A surface-coloured edge keeps neighbouring cells apart.
    map.addLayer({ id: "hexes-edge", type: "line", source: "hexes", paint: { "line-color": surface, "line-width": 1 } })

    if (this.ringValue.length) {
      map.addSource("area", { type: "geojson", data: { type: "Feature", properties: {}, geometry: { type: "Polygon", coordinates: [this.ringValue] } } })
      map.addLayer({ id: "area-line", type: "line", source: "area", paint: { "line-color": ink, "line-width": 2 } })
    }
    map.addSource("inside", { type: "geojson", data: { type: "FeatureCollection", features: this.insideValue.map((point) => ({
      type: "Feature", properties: {}, geometry: { type: "Point", coordinates: point }
    })) } })
    map.addLayer({ id: "inside", type: "circle", source: "inside", paint: { "circle-radius": 4, "circle-color": ink, "circle-stroke-color": surface, "circle-stroke-width": 2 } })

    map.addSource("draft", { type: "geojson", data: this.draftShape() })
    map.addLayer({ id: "draft-line", type: "line", source: "draft", paint: { "line-color": ink, "line-width": 2, "line-dasharray": [2, 2] } })
    map.addLayer({ id: "draft-corners", type: "circle", source: "draft", filter: ["==", ["geometry-type"], "Point"], paint: { "circle-radius": 4, "circle-color": surface, "circle-stroke-color": ink, "circle-stroke-width": 2 } })
  }

  hover(event) {
    const { count, fare } = event.features[0].properties
    this.popup.setLngLat(event.lngLat).setText(`${count} pickup${count === 1 ? "" : "s"}, mean fare $${Number(fare).toFixed(2)}`).addTo(this.map)
  }

  add(lngLat) {
    if (this.draft.length >= 20) return // Pickup::MAX_CORNERS
    const at = lngLat.wrap ? lngLat.wrap() : lngLat
    const corner = [+at.lng.toFixed(6), +at.lat.toFixed(6)]
    if (this.draft.at(-1)?.join() === corner.join()) return // the second click of a double click
    this.draft.push(corner)
    this.update()
  }

  undo() {
    this.draft.pop()
    this.update()
  }

  // The draft as corners plus the closed outline, and the form in step.
  update() {
    this.map?.getSource("draft")?.setData(this.draftShape())
    const n = this.draft.length
    this.areaTarget.value = this.draft.map(([lng, lat]) => `${lng} ${lat}`).join(",")
    this.searchTarget.disabled = n < 3
    this.hintTarget.textContent = n === 0 ? "Click the map to add corners." : `${n} corner${n === 1 ? "" : "s"}${n < 3 ? `, add ${3 - n} more` : ""}.`
  }

  draftShape() {
    const corners = this.draft.map((corner) => ({ type: "Feature", properties: {}, geometry: { type: "Point", coordinates: corner } }))
    const line = this.draft.length > 1
      ? [{ type: "Feature", properties: {}, geometry: { type: "LineString", coordinates: [...this.draft, ...(this.draft.length > 2 ? [this.draft[0]] : [])] } }]
      : []
    return { type: "FeatureCollection", features: [...line, ...corners] }
  }
}
