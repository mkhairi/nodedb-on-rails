import { Controller } from "@hotwired/stimulus"

const SAMPLES = 60

// Samples the waiting count of each station card every 2 s and draws the last
// 60 samples, oldest left. The chart element is data-turbo-permanent: a
// station button loads the page again, the element moves over, and Stimulus
// reconnects this same controller, so the samples stay. A page from the Turbo
// cache holds old points, and the first sample replaces them.
export default class extends Controller {
  static targets = ["line"]
  static values = { max: Number }

  connect() {
    this.samples ??= this.lineTargets.map(() => [])
    // A preview shows cached cards, so it takes no sample.
    if (!document.documentElement.hasAttribute("data-turbo-preview")) this.sample()
    this.timer = setInterval(() => this.sample(), 2000)
  }

  disconnect() {
    clearInterval(this.timer)
  }

  sample() {
    // The feed poll pauses in a hidden tab, so the cards hold old counts.
    if (document.hidden) return
    this.lineTargets.forEach((line, i) => {
      const waiting = document.querySelector(`#station-${line.dataset.station} [data-waiting]`)
      if (!waiting) return
      const series = this.samples[i]
      // A full queue reads "50+".
      series.push(Math.min(parseInt(waiting.textContent, 10) || 0, this.maxValue))
      if (series.length > SAMPLES) series.shift()
      line.setAttribute("points", series.map((v, x) => `${x * 10},${100 - (v * 100) / this.maxValue}`).join(" "))
    })
  }
}
