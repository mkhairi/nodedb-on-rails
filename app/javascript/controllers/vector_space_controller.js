import { Controller } from "@hotwired/stimulus"
import { palette, styleGraph, loadGraph, GraphStage } from "helpers/graph_style"

const S = 100 // scene units per embedding unit
const HUES = { systems: "glacier", ml: "saffron", product: "rust" } // palette keys
const pin = (node, [x, y, z]) => Object.assign(node, { x: x * S, y: y * S, z: z * S, fx: x * S, fy: y * S, fz: z * S })
const esc = (text) => String(text ?? "").replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c])

// The articles at their embeddings in 3D, and a query point the sliders move.
// Each move runs the search and links the query to its nearest neighbours.
export default class extends Controller {
  static targets = ["canvas", "status", "hits", "axis", "axisValue"]
  static values = { pointsUrl: String, searchUrl: String, library: String }

  async connect() {
    this.aborter = new AbortController()
    const { signal } = this.aborter
    this.nodes = []
    this.axes = []
    this.seq = 0
    let three
    try {
      three = await loadGraph(this.libraryValue)
    } catch {
      if (!signal.aborted) this.statusTarget.textContent = "The 3D library did not load."
      return
    }
    if (signal.aborted) return // the page went while the library loaded

    const el = this.canvasTarget
    try {
      this.graph = styleGraph(new ForceGraph3D(el, { controlType: "orbit" }))
        .width(el.clientWidth).height(el.clientHeight)
        .nodeLabel((node) => node.title ? `${esc(node.title)} (${esc(node.topic || "untagged")})` : esc(node.name))
        .nodeVal((node) => node.val)
        .linkWidth((link) => link.hit ? 1.5 : 0.4)
    } catch (error) {
      this.statusTarget.textContent = `The 3D view needs WebGL: ${error.message}`
      return
    }
    this.colors()
    this.stage = new GraphStage(el, this.graph, three, { size: (node) => node.val, first: (node) => node.id === "__query", stem: (node) => !node.mark })
    this.resizer = new ResizeObserver(() => this.graph.width(el.clientWidth).height(el.clientHeight))
    this.resizer.observe(el)

    try {
      const { points } = await this.json(this.pointsUrlValue)
      const nodes = points.filter((point) => point.vec.length === 3)
        .map((point) => pin({ ...point, val: 3, hue: HUES[point.topic] || "muted" }, point.vec))
      const marks = [["__origin", "origin", [0, 0, 0]], ["__x", "systems axis", [1.1, 0, 0]],
        ["__y", "ml axis", [0, 1.1, 0]], ["__z", "product axis", [0, 0, 1.1]]]
      marks.forEach(([id, name, at]) => nodes.push(pin({ id, name, val: 0.5, hue: "edge", mark: true }, at)))
      nodes.push(pin({ id: "__query", name: "query", val: 8, hue: "bone" }, this.query))
      this.nodes = nodes // a slider moves the query from here on
      this.stage.tag(nodes, (node) => node.title || node.name || "(untitled)")
      // The floor is ml = 0, so a stem shows the ml weight. The horizon holds
      // the query at systems = product = 1.
      this.stage.setFloor({ x: 0, y: 0, z: 0, radius: 1.25 * S })
      this.axes = ["__x", "__y", "__z"].map((id) => ({ source: "__origin", target: id }))
      await this.search()
      if (signal.aborted) return
      this.graph.cameraPosition({ x: 170, y: 130, z: 210 }, { x: 45, y: 45, z: 45 })
    } catch (error) {
      if (!signal.aborted) this.statusTarget.textContent = `Vector load error: ${error.message}`
    }
  }

  disconnect() {
    this.aborter.abort()
    this.stage?.remove()
    clearTimeout(this.debounce)
    this.resizer?.disconnect()
    this.graph?._destructor()
    this.graph = this.resizer = this.stage = null
  }

  // A new accessor makes the library re-read the colours after a theme change.
  colors() {
    if (!this.graph) return // a theme change while the library loads
    const p = palette()
    this.graph.nodeColor((node) => p[node.hue])
      .linkColor((link) => link.hit ? p.bone : p.edge)
    this.stage?.colors()
  }

  move() {
    if (!this.nodes.length) return
    clearTimeout(this.debounce)
    this.debounce = setTimeout(() => this.search(), 150)
  }

  async search() {
    const { signal } = this.aborter
    const mine = ++this.seq
    const query = this.query
    this.axisTargets.forEach((axis, i) => { this.axisValueTargets[i].textContent = axis.value })
    pin(this.nodes.find((node) => node.id === "__query"), query)
    try {
      const body = await this.json(`${this.searchUrlValue}?q=${query.map((v) => v.toFixed(2)).join(",")}`)
      // A slower, older response never overwrites a newer one.
      if (mine !== this.seq) return
      const known = new Set(this.nodes.map((node) => node.id))
      const links = body.results.filter((result) => known.has(result.id))
        .map((result) => ({ source: "__query", target: result.id, hit: true }))
      this.graph.graphData({ nodes: this.nodes, links: this.axes.concat(links) })
      this.hitsTarget.innerHTML = body.results.map((result) =>
        `<li class="flex justify-between gap-2"><span>${esc(result.title || "(untitled)")}</span>` +
        `<span class="badge" data-variant="outline">${result.distance == null ? "n/a" : result.distance.toFixed(4)}</span></li>`).join("")
      this.statusTarget.textContent = `Query [${query.map((v) => v.toFixed(2)).join(", ")}]: ${body.results.length} nearest neighbours.`
    } catch (error) {
      if (!signal.aborted && mine === this.seq) this.statusTarget.textContent = `Search error: ${error.message}`
    }
  }

  get query() {
    return this.axisTargets.map((axis) => +axis.value)
  }

  async json(url) {
    const { signal } = this.aborter
    const response = await fetch(url, { headers: { Accept: "application/json" }, signal })
    const body = await response.json()
    signal.throwIfAborted()
    if (!response.ok) throw new Error(body.error || response.status)
    return body
  }
}
