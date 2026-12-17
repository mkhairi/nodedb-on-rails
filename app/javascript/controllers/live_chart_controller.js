import { Controller } from "@hotwired/stimulus"
import { loadScript } from "helpers/load_script"
import { chartLook } from "helpers/chart_look"

// Three area charts of the sys.* gauges, polled every 3 s.
const PANELS = {
  "sys.cpu_load": { target: "cpu", label: "CPU load (1m)", color: "#206bc4", suffix: "" },
  "sys.mem_mb": { target: "mem", label: "Process RSS (MB)", color: "#2fb344", suffix: " MB" },
  "sys.disk_pct": { target: "disk", label: "Disk / used (%)", color: "#f76707", suffix: "%" }
}

function options({ label, color, suffix }) {
  const look = chartLook()
  return {
    ...look,
    chart: { type: "area", height: 220, animations: { enabled: true, dynamicAnimation: { speed: 800 } },
             toolbar: { show: false }, zoom: { enabled: false }, ...look.chart },
    series: [{ name: label, data: [] }],
    stroke: { curve: "smooth", width: 2 },
    fill: { type: "gradient", gradient: { opacityFrom: 0.35, opacityTo: 0.05 } },
    colors: [color],
    dataLabels: { enabled: false },
    title: { text: label, style: { fontSize: "13px" } },
    xaxis: { type: "datetime", labels: { datetimeUTC: false } },
    yaxis: { labels: { formatter: (v) => (v == null ? "" : v.toFixed(1) + suffix) }, min: 0 },
    tooltip: { x: { format: "HH:mm:ss" }, ...look.tooltip }
  }
}

export default class extends Controller {
  static values = { url: String, library: String }
  static targets = ["cpu", "mem", "disk", "status"]

  async connect() {
    this.charts = {}
    this.aborter = new AbortController()
    const { signal } = this.aborter
    // A page from the Turbo cache can hold old charts.
    for (const { target } of Object.values(PANELS)) this[`${target}Target`].replaceChildren()
    try {
      await loadScript(this.libraryValue)
    } catch (error) {
      if (!signal.aborted) this.statusTarget.textContent = `feed error: ${error.message}`
      return
    }
    if (signal.aborted) return // the page went while the library loaded
    for (const [name, panel] of Object.entries(PANELS)) {
      this.charts[name] = new ApexCharts(this[`${panel.target}Target`], options(panel))
      this.charts[name].render()
    }
    this.tick()
    this.timer = setInterval(() => this.tick(), 3000)
  }

  disconnect() {
    this.aborter.abort()
    clearInterval(this.timer)
    Object.values(this.charts).forEach((chart) => chart.destroy())
  }

  retheme() {
    Object.values(this.charts).forEach((chart) => chart.updateOptions(chartLook()))
  }

  async tick() {
    const { signal } = this.aborter
    try {
      const response = await fetch(this.urlValue, { headers: { Accept: "application/json" }, signal })
      const body = await response.json()
      if (!response.ok) throw new Error(body.error || response.status)
      body.series.forEach(({ name, data }) => this.charts[name]?.updateSeries([{ name: PANELS[name].label, data }]))
      const points = body.series.reduce((sum, { data }) => sum + data.length, 0)
      this.statusTarget.textContent = `live · ${new Date().toLocaleTimeString()} · ${points} points in window`
    } catch (error) {
      if (!signal.aborted) this.statusTarget.textContent = `feed error: ${error.message} (retrying)`
    }
  }
}
