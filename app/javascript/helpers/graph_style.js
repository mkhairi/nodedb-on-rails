// The AQL graph look for a ForceGraph3D in either theme: flat colours, no
// alpha, the page background behind the canvas, names as page text beside
// each node, a hull around each node, and a floor with a stem down from each
// node, fogged toward the page background.
import { loadScript } from "helpers/load_script"

// AQL's palette. `bone` is the strongest foreground: light on dark, dark on
// light. `edge` is `muted` mixed 45% toward AQL's background.
const DARK = { bone: "#e8e6e1", muted: "#7b8794", edge: "#4b545d", line: "#232c36", glacier: "#57a9ae", saffron: "#d9a536", rust: "#cb5f53" }
const LIGHT = { bone: "#161c22", muted: "#616c77", edge: "#a0a7ae", line: "#d6dbe1", glacier: "#277479", saffron: "#87650f", rust: "#a83a2d" }
export const palette = () => document.documentElement.classList.contains("dark") ? DARK : LIGHT

// The library, and the three.js parts the floor and the hulls need. Every page
// loads the controllers, so the parts load here, on a graph page only.
export async function loadGraph(url) {
  const [, three] = await Promise.all([loadScript(url), import("three-parts")])
  return three
}

// A transparent canvas, so the container's page background shows in both
// themes. Unlit: only the ambient light, white at pi, so each sphere shows its
// flat colour.
export function styleGraph(graph) {
  graph.backgroundColor("rgba(0,0,0,0)").showNavInfo(false)
    .nodeOpacity(1).nodeResolution(16).linkOpacity(1)
  const [ambient] = graph.lights()
  ambient.color.set(0xffffff)
  graph.lights([ambient])
  return graph
}

const LABEL = "absolute left-0 top-0 whitespace-nowrap [text-shadow:0_0_3px_var(--background)]"
const PLAIN = `${LABEL} text-[#616c77] dark:text-[#a7a9ab]`
const BRIGHT = `${LABEL} text-[#161c22] dark:text-[#e8e6e1] outline-1 outline-offset-4 outline-dashed outline-[#161c22] dark:outline-[#e8e6e1]`

// The box around the placed nodes' centres, null without one. The library's
// getGraphBbox() walks every mesh, too slow for each frame.
function bounds(nodes) {
  const box = { x: [Infinity, -Infinity], y: [Infinity, -Infinity], z: [Infinity, -Infinity] }
  for (const node of nodes) {
    if (node.x === undefined) continue
    for (const axis in box) {
      box[axis][0] = Math.min(box[axis][0], node[axis])
      box[axis][1] = Math.max(box[axis][1], node[axis])
    }
  }
  return box.x[0] === Infinity ? null : box
}

// The page background as a colour three reads. The computed style is oklch,
// so a 1x1 canvas converts it.
function ground(el) {
  const ctx = document.createElement("canvas").getContext("2d", { willReadFrequently: true })
  ctx.fillStyle = getComputedStyle(el).backgroundColor
  ctx.fillRect(0, 0, 1, 1)
  const [r, g, b] = ctx.getImageData(0, 0, 1, 1).data
  return `rgb(${r},${g},${b})`
}

// A circle of `n` line segments on the floor, as positions for LineSegments.
function circle(x, y, z, r, n = 96) {
  const out = []
  for (let i = 0; i < n; i++) {
    const a = 2 * Math.PI * i / n, b = 2 * Math.PI * (i + 1) / n
    out.push(x + r * Math.cos(a), y, z + r * Math.sin(a), x + r * Math.cos(b), y, z + r * Math.sin(b))
  }
  return out
}

// Labels, hulls, floor and fog, updated each frame: the camera tween, an orbit
// drag and the force layout all move nodes.
//
// A label sits right of its node on screen. `size` gives a node's nodeVal. The
// `first` node, then the nodes `keep` accepts, then larger nodes place first.
// Only the first LABELS nodes in that order get one: each label costs layout
// work in every frame, and a crowded view hides most of them. A label that overlaps a
// placed one, or a node behind the camera, hides for that frame. The `first`
// node labels in the strongest colour inside a dashed bracket. The layer sits
// under the canvas, so the hover tooltip stays on top.
//
// A hull is an inverted shell in the page colour, HULL x the body radius. It
// hides what is behind it, so overlapping bodies stay apart and labels sit
// outside it. All hulls share one geometry and one material. The library's
// three.js and three-parts each number geometries and materials from 0, and
// the renderer caches by those numbers.
//
// The floor shows once setFloor() places it: three rings and a rust horizon,
// and a stem down from each node that `stem` accepts. The fog starts at 0.9x
// the camera distance to the graph centre. It ends at 2.4x, or past the far
// side of the graph when that is farther. The labels are page text and take
// no fog.
const HULL = 1.18
const LABELS = 100

export class GraphStage {
  constructor(el, graph, three, { size, first, keep = () => false, stem = () => true }) {
    Object.assign(this, { el, graph, size, first, keep, stem })
    this.labelled = []
    // ForceGraph3D cleared the element, so a copy restored from the Turbo cache is gone.
    this.layer = document.createElement("div")
    this.layer.className = "pointer-events-none absolute inset-0 overflow-hidden font-mono text-[11px]"
    el.prepend(this.layer)
    const lines = (name) => Object.assign(new three.LineSegments(new three.BufferGeometry(), new three.LineBasicMaterial()),
      { name, visible: false, frustumCulled: false })
    this.stems = lines("stems")
    this.stems.geometry.setDrawRange(0, 0) // none until a frame draws them
    this.rings = lines("floor-rings")
    this.horizon = lines("floor-horizon")
    this.attribute = (values) => new three.BufferAttribute(values, 3)
    this.fog = new three.Fog()
    this.hullGeometry = new three.IcosahedronGeometry(1, 2)
    this.hullMaterial = new three.MeshBasicMaterial({ side: three.BackSide })
    graph.nodeThreeObjectExtend(true)
      .nodeThreeObject((node) => (node.hull = Object.assign(new three.Mesh(this.hullGeometry, this.hullMaterial), { name: "hull" })))
    graph.scene().add(this.stems, this.rings, this.horizon)
    graph.scene().fog = this.fog
    this.colors()
    this.track()
  }

  // The floor plane at height `y`, its rings around (x, z) out to `radius`.
  setFloor({ x, y, z, radius }) {
    this.floor = y
    this.rings.geometry.setAttribute("position", this.attribute(new Float32Array([1, 2, 3].flatMap((k) => circle(x, y, z, radius * k / 3)))))
    this.horizon.geometry.setAttribute("position", this.attribute(new Float32Array(circle(x, y, z, radius * 1.15))))
    this.stems.visible = this.rings.visible = this.horizon.visible = true
  }

  colors() {
    const p = palette()
    const page = ground(this.el)
    this.fog.color.set(page)
    this.hullMaterial.color.set(page)
    this.stems.material.color.set(p.line)
    this.rings.material.color.set(p.line)
    this.horizon.material.color.set(p.rust)
  }

  tag(nodes, text) {
    this.labelled = [...nodes].sort((a, b) => this.first(b) - this.first(a) || this.keep(b) - this.keep(a) || this.size(b) - this.size(a)).slice(0, LABELS)
    this.layer.replaceChildren(...this.labelled.map((node) => {
      node.tag = document.createElement("span")
      node.tag.dataset.graphLabel = node.id
      node.tag.textContent = text(node)
      node.tag.className = this.first(node) ? BRIGHT : PLAIN
      node.tag.style.visibility = "hidden" // until track() places it
      return node.tag
    }))
  }

  track() {
    this.frame = requestAnimationFrame(() => this.track())
    this.drawFloor()
    const m = this.graph.camera().matrixWorld.elements // [0..2] right axis, [8..10] back axis, [12..14] position
    for (const node of this.graph.graphData().nodes) node.hull?.scale.setScalar(HULL * this.radius(node))
    const placed = []
    for (const node of this.labelled) {
      if (node.x === undefined) continue // not placed yet
      const r = HULL * this.radius(node)
      const { x, y } = this.graph.graph2ScreenCoords(node.x, node.y, node.z)
      const edge = this.graph.graph2ScreenCoords(node.x + m[0] * r, node.y + m[1] * r, node.z + m[2] * r)
      const left = x + Math.hypot(edge.x - x, edge.y - y) + 6
      const box = { left, right: left + (node.tag.width ||= node.tag.offsetWidth), top: y - 8, bottom: y + 8 } // measured once
      const behind = (node.x - m[12]) * m[8] + (node.y - m[13]) * m[9] + (node.z - m[14]) * m[10] >= 0
      const hidden = behind || placed.some((p) => box.left < p.right && box.right > p.left && box.top < p.bottom && box.bottom > p.top)
      node.tag.style.visibility = hidden ? "hidden" : ""
      if (!hidden) placed.push(box)
      node.tag.style.transform = `translate(${left}px, ${y}px) translateY(-50%)`
    }
  }

  // The library's sphere radius.
  radius(node) {
    return Math.cbrt(this.size(node) || 1) * this.graph.nodeRelSize()
  }

  drawFloor() {
    const box = bounds(this.graph.graphData().nodes)
    if (!box) { this.stems.geometry.setDrawRange(0, 0); return } // no nodes left
    const camera = this.graph.camera().position
    const d = Math.hypot(camera.x - (box.x[0] + box.x[1]) / 2, camera.y - (box.y[0] + box.y[1]) / 2, camera.z - (box.z[0] + box.z[1]) / 2)
    if (!Number.isFinite(d)) return // no node placed yet
    this.fog.near = 0.9 * d
    const reach = Math.hypot(box.x[1] - box.x[0], box.y[1] - box.y[0], box.z[1] - box.z[0]) / 2
    this.fog.far = Math.max(2.4 * d, d + 2 * reach)
    if (this.floor === undefined) return
    const nodes = this.graph.graphData().nodes.filter((node) => node.x !== undefined && this.stem(node))
    const geometry = this.stems.geometry
    let at = geometry.getAttribute("position")
    if (!at || at.count < 2 * nodes.length) geometry.setAttribute("position", at = this.attribute(new Float32Array(6 * nodes.length)))
    nodes.forEach((node, i) => { at.setXYZ(2 * i, node.x, node.y, node.z); at.setXYZ(2 * i + 1, node.x, this.floor, node.z) })
    at.needsUpdate = true
    geometry.setDrawRange(0, 2 * nodes.length)
  }

  remove() {
    cancelAnimationFrame(this.frame)
    this.layer.remove()
    for (const lines of [this.stems, this.rings, this.horizon]) {
      lines.removeFromParent()
      lines.geometry.dispose()
      lines.material.dispose()
    }
    this.hullGeometry.dispose()
    this.hullMaterial.dispose()
  }
}
