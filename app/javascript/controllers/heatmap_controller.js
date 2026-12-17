import { Controller } from "@hotwired/stimulus"
import { loadScript } from "helpers/load_script"
import { chartLook } from "helpers/chart_look"

// One flat colour per label band. The band limits come from ElevationGrid.
const COLORS = { valley: "#60a5fa", plain: "#4ade80", slope: "#fbbf24", ridge: "#f87171" }
// A cell nobody surveyed has y null. A null compares as 0, which sits in the
// valley band, so the chart gets a value below every real height and a range
// of its own with a faint neutral fill.
const EMPTY = -1000000

export default class extends Controller {
  static values = { series: Array, ranges: Array, library: String }

  async connect() {
    this.chart = null
    this.aborter = new AbortController()
    const { signal } = this.aborter
    this.element.replaceChildren() // a page from the Turbo cache can hold an old chart
    if (!this.seriesValue.length) return
    await loadScript(this.libraryValue)
    if (signal.aborted) return // the page went while the library loaded
    this.chart = new ApexCharts(this.element, this.options())
    this.chart.render()
  }

  disconnect() {
    this.aborter.abort()
    this.chart?.destroy()
  }

  retheme() {
    this.chart?.updateOptions(chartLook())
  }

  options() {
    const series = this.seriesValue
    const ranges = this.rangesValue.map((range) => ({ ...range, color: COLORS[range.name] }))
    ranges.push({ from: EMPTY, to: EMPTY, color: "rgba(128, 128, 128, 0.12)", name: "not surveyed" })
    const cells = series.map((row) => ({
      name: row.name,
      // x goes in as text. A numeric x makes ApexCharts size each cell for
      // a domain that starts at 0, so a window that starts higher draws short.
      data: row.data.map((point) => ({ x: String(point.x), y: point.y == null ? EMPTY : point.y }))
    }))
    const look = chartLook()
    return {
      ...look,
      chart: { type: "heatmap", height: Math.max(240, series.length * 16 + 110),
               toolbar: { show: false }, zoom: { enabled: false }, ...look.chart },
      series: cells,
      plotOptions: { heatmap: { radius: 0, enableShades: false, colorScale: { ranges } } },
      dataLabels: { enabled: false },
      stroke: { width: 0 },
      legend: { position: "bottom" },
      // A wide window labels every fifth column, so the labels stay apart
      // on a narrow screen.
      xaxis: { type: "category", title: { text: "lon" }, tooltip: { enabled: false },
               labels: { rotate: 0, formatter: (v) => (cells[0].data.length > 16 && v % 5 !== 0 ? "" : v) } },
      yaxis: { title: { text: "lat" }, labels: { formatter: (v) => v } },
      tooltip: {
        ...look.tooltip,
        // Reads the parsed series, which still has null for a blank cell.
        custom: ({ seriesIndex, dataPointIndex }) => {
          const row = series[seriesIndex]
          const point = row.data[dataPointIndex]
          const height = point.y == null ? "not surveyed" : point.y.toFixed(1) + " m"
          return `<div class="px-2 py-1 text-sm">lon ${point.x}, lat ${row.name}: ${height}</div>`
        }
      }
    }
  }
}
