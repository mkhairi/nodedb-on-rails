// The AQL graph look for a ForceGraph3D in either theme: flat colours, no
// alpha, the page background behind the canvas, and names as page text
// beside each node.

// AQL's palette. `bone` is the strongest foreground: light on dark, dark on
// light. `edge` is `muted` mixed 45% toward AQL's background.
const DARK = { bone: "#e8e6e1", muted: "#7b8794", edge: "#4b545d", glacier: "#57a9ae", saffron: "#d9a536", rust: "#cb5f53" }
const LIGHT = { bone: "#161c22", muted: "#616c77", edge: "#a0a7ae", glacier: "#277479", saffron: "#87650f", rust: "#a83a2d" }
export const palette = () => document.documentElement.classList.contains("dark") ? DARK : LIGHT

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

// One label per node, right of it on screen, moved each frame: the camera
// tween, an orbit drag and the force layout all move nodes. `size` gives a
// node's nodeVal. The `first` node and then larger nodes place first. A label
// that overlaps a placed one, or a node behind the camera, hides for that
// frame. The `first` node labels in the strongest colour inside a dashed
// bracket. The layer sits under the canvas, so the hover tooltip stays on top.
export class GraphLabels {
  constructor(el, graph, { size, first }) {
    Object.assign(this, { graph, size, first })
    // ForceGraph3D cleared the element, so a copy restored from the Turbo cache is gone.
    this.layer = document.createElement("div")
    this.layer.className = "pointer-events-none absolute inset-0 overflow-hidden font-mono text-[11px]"
    el.prepend(this.layer)
    this.track()
  }

  tag(nodes, text) {
    this.layer.replaceChildren(...nodes.map((node) => {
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
    const m = this.graph.camera().matrixWorld.elements // [0..2] right axis, [8..10] back axis, [12..14] position
    const rel = this.graph.nodeRelSize()
    const placed = []
    const nodes = this.graph.graphData().nodes.filter((node) => node.tag && node.x !== undefined)
      .sort((a, b) => this.first(b) - this.first(a) || this.size(b) - this.size(a))
    for (const node of nodes) {
      const r = Math.cbrt(this.size(node)) * rel // the library's sphere radius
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

  remove() {
    cancelAnimationFrame(this.frame)
    this.layer.remove()
  }
}
