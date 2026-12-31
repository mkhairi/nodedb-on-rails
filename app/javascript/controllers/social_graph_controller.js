import { Controller } from "@hotwired/stimulus"
import { palette, styleGraph, loadGraph, GraphStage } from "helpers/graph_style"

const label = (node) => node.name || node.id
// A link end is an id until the layout starts, then the node itself.
const end = (node) => node?.id ?? node
const band = (p, norm) => norm >= 0.5 ? p.glacier : norm >= 0.2 ? p.saffron : p.rust
// nodeLabel renders HTML, and names come from the node form.
const esc = (text) => String(text ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c])

// The social graph in 3D. Node size follows `score`: the global PageRank,
// or the rank personalized to the clicked person (`seed`). Node colour is
// the rank band, or in `community` mode the Louvain community: one of the
// `slots` colours, muted past them. A `path` of ids lights its people and
// the follow of each hop.
export default class extends Controller {
  static targets = ["canvas", "status", "reset"]
  static values = { graphUrl: String, recommendUrl: String, library: String, path: Array, mode: String, slots: Object }

  async connect() {
    const path = this.pathValue
    this.onPath = new Set(path)
    this.hops = new Set(path.slice(1).map((id, i) => `${path[i]}>${id}`))
    this.aborter = new AbortController()
    const { signal } = this.aborter
    this.seed = null
    this.signature = ""
    this.resetTarget.hidden = true // a cached page can show it
    let three
    try {
      three = await loadGraph(this.libraryValue)
    } catch {
      if (!signal.aborted) this.statusTarget.textContent = "The 3D library did not load."
      return
    }
    if (signal.aborted) return // the page went while the library loaded

    const el = this.canvasTarget
    let fitted = false
    try {
      this.graph = styleGraph(new ForceGraph3D(el, { controlType: "orbit" }))
        .width(el.clientWidth).height(el.clientHeight)
        .nodeLabel((node) => `${esc(label(node))} · ${(node.score || 0).toFixed(4)}${this.byCommunity && node.community != null ? ` · community ${node.community + 1}` : ""}`)
        .nodeRelSize(2)
        .linkDirectionalArrowLength(4).linkDirectionalArrowRelPos(1)
        .linkWidth((link) => this.lit(link) ? 1.5 : 0)
        .linkDirectionalParticles((link) => this.lit(link) ? 3 : 0).linkDirectionalParticleWidth(3)
        .onNodeClick((node) => this.personalize(node))
        .cooldownTicks(120)
        .onEngineStop(() => {
          const floor = this.placeFloor()
          if (fitted || !floor) return
          fitted = true
          this.home(floor)
        })
    } catch (error) {
      this.statusTarget.textContent = `The 3D view needs WebGL: ${error.message}`
      return
    }
    this.stage = new GraphStage(el, this.graph, three, { size: (node) => node.size, first: (node) => node.id === this.seed, keep: (node) => this.lit(node) })
    // People with no follows drift off screen under unbounded repulsion.
    this.graph.d3Force("charge").distanceMax(90)
    this.load()
    this.timer = setInterval(() => this.load(), 5000)
    this.resizer = new ResizeObserver(() => this.graph.width(el.clientWidth).height(el.clientHeight))
    this.resizer.observe(el)
  }

  disconnect() {
    this.aborter.abort()
    this.stage?.remove()
    clearInterval(this.timer)
    this.resizer?.disconnect()
    this.graph?._destructor()
    this.graph = this.resizer = this.stage = null
  }

  reset() {
    this.seed = null
    this.resetTarget.hidden = true
    this.graph.graphData().nodes.forEach((node) => { node.score = node.rank })
    this.paint()
    this.statusTarget.textContent = `Global PageRank${this.byCommunity ? " sizes the nodes" : ""}. Click a person to personalize it.`
  }

  // Polled every 5 s: a new node or edge redraws the graph and keeps the
  // positions of the nodes already placed.
  async load() {
    const { signal } = this.aborter
    try {
      const data = await this.json(this.graphUrlValue)
      const signature = `${data.nodes.map((node) => node.id).sort().join()}|${data.links.map((link) => `${link.source}>${link.target}`).sort().join()}`
      if (signature === this.signature) return
      this.signature = signature
      const old = Object.fromEntries(this.graph.graphData().nodes.map((node) => [node.id, node]))
      data.nodes.forEach((node) => {
        const previous = old[node.id]
        if (previous) Object.assign(node, { x: previous.x, y: previous.y, z: previous.z })
        node.score = this.seed ? (previous ? previous.score : 0) : node.rank
      })
      this.graph.graphData(data)
      this.paint()
      if (!this.seed) {
        this.statusTarget.textContent = `${data.nodes.length} people, ${data.links.length} follows. ` +
          (this.byCommunity ? "Node colour shows the Louvain community, node size the global PageRank." : "Node size and colour show the global PageRank.") +
          " Click a person to personalize it."
      }
    } catch (error) {
      if (!signal.aborted) this.statusTarget.textContent = `Graph error: ${error.message}`
    }
  }

  async personalize(node) {
    const { signal } = this.aborter
    const previous = this.seed
    this.seed = node.id
    this.statusTarget.textContent = `Running personalized PageRank from ${label(node)}...`
    try {
      const body = await this.json(`${this.recommendUrlValue}?seed=${encodeURIComponent(node.id)}`)
      // A later click or a reset wins over this response.
      if (this.seed !== node.id) return
      const nodes = this.graph.graphData().nodes
      nodes.forEach((each) => { each.score = body.ranks[each.id] || 0 })
      this.paint()
      const top = nodes.filter((each) => each.id !== this.seed && each.score > 0)
        .sort((a, b) => b.score - a.score).slice(0, 3).map(label)
      this.statusTarget.textContent = `PageRank personalized to ${label(node)}. Closest: ${top.join(", ") || "nobody"}.`
      this.resetTarget.hidden = false
    } catch (error) {
      if (signal.aborted || this.seed !== node.id) return
      this.seed = previous
      this.statusTarget.textContent = `PageRank error: ${error.message}`
    }
  }

  paint() {
    const nodes = this.graph.graphData().nodes
    const max = Math.max(...nodes.map((node) => node.score || 0), 1e-9)
    nodes.forEach((node) => {
      node.norm = (node.score || 0) / max
      node.size = 1 + 24 * node.norm
    })
    this.graph.nodeVal((node) => node.size)
    this.colors()
    this.stage.tag(nodes, label)
  }

  get byCommunity() { return this.modeValue === "community" }

  // A person on the path, or a follow from one person of the path to the next.
  lit(item) {
    return "source" in item ? this.hops.has(`${end(item.source)}>${end(item.target)}`) : this.onPath.has(item.id)
  }

  // A new accessor makes the library re-read the colours: after a rank
  // change and after a theme change.
  colors() {
    if (!this.graph) return // a theme change while the library loads
    const p = palette()
    const slots = this.slotsValue[document.documentElement.classList.contains("dark") ? "dark" : "light"] || []
    const fill = (node) => this.byCommunity ? (slots[node.community] ?? p.muted) : band(p, node.norm)
    this.graph.nodeColor((node) => node.id === this.seed || this.lit(node) ? p.bone : fill(node))
      .linkColor((link) => this.lit(link) ? p.bone : p.edge)
      .linkDirectionalArrowColor((link) => this.lit(link) ? p.bone : p.muted)
      .linkDirectionalParticleColor(() => p.saffron)
    this.stage?.colors()
  }

  // The floor goes below the lowest node once the layout settles, and again
  // after a reload adds a node.
  placeFloor() {
    const box = this.graph.getGraphBbox()
    if (!box) return null
    const floor = { x: (box.x[0] + box.x[1]) / 2, y: box.y[0] - Math.max(0.15 * (box.y[1] - box.y[0]), 10), z: (box.z[0] + box.z[1]) / 2,
      radius: Math.hypot(box.x[1] - box.x[0], box.z[1] - box.z[0]) / 2, top: box.y[1] }
    this.stage.setFloor(floor)
    return floor
  }

  // The first view: from above, far enough to hold the nodes and the floor
  // out to its horizon. zoomToFit frames the nodes only.
  home({ x, y, z, radius, top }) {
    const camera = this.graph.camera()
    const tan = Math.tan(camera.fov * Math.PI / 360) // half the vertical field of view
    const half = Math.min(Math.atan(tan), Math.atan(tan * camera.aspect))
    const d = Math.hypot(1.15 * radius, (top - y) / 2) / Math.sin(half)
    const centre = { x, y: (top + y) / 2, z }
    this.graph.cameraPosition({ x, y: centre.y + 0.45 * d, z: z + 0.9 * d }, centre, 400)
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
