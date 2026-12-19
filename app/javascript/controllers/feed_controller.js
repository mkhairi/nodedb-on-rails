import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

// Refreshes the order feed every 2 s. The server answers with morph updates
// for the rows and the stations. A morph keeps the buttons in place, so a
// refresh does not take the focus or a half-done click away.
export default class extends Controller {
  static values = { url: String }
  static targets = ["status", "paused"]

  connect() {
    this.errors = 0
    this.aborter = new AbortController()
    // The first refresh comes early: an event reaches the stream a few
    // milliseconds after the write that led to this page.
    this.timer = setTimeout(() => this.tick(), 300)
  }

  disconnect() {
    clearTimeout(this.timer)
    this.aborter.abort()
  }

  // The reader opens the query line. The server never renders it open.
  keepOpen(event) {
    if (event.detail.attributeName === "open") event.preventDefault()
  }

  async tick() {
    const { signal } = this.aborter
    try {
      if (!document.hidden) {
        // The request ends on a leave or after 10 s. AbortSignal.any does the
        // same, but Safari 17.2 and Firefox 121, which Rails admits, lack it.
        const request = new AbortController()
        const stop = () => request.abort(signal.reason)
        const timeout = setTimeout(() => request.abort(new DOMException("signal timed out", "TimeoutError")), 10000)
        signal.addEventListener("abort", stop)
        // The page path tells the server which order is open, so its row
        // keeps the mark.
        const url = new URL(this.urlValue, location.href)
        url.searchParams.set("path", location.pathname)
        // The use case pane posts pane=about, so the station forms keep it.
        const pane = new URLSearchParams(location.search).get("pane")
        if (pane) url.searchParams.set("pane", pane)
        let response, body
        try {
          response = await fetch(url, { signal: request.signal })
          body = await response.text()
        } finally {
          clearTimeout(timeout)
          signal.removeEventListener("abort", stop)
        }
        signal.throwIfAborted()
        if (!response.ok) throw new Error(body)
        Turbo.renderStreamMessage(body.trim())
        this.errors = 0
        this.statusTarget.textContent = `Updates every 2 s. Last update ${new Date().toLocaleTimeString()}.`
      }
    } catch (error) {
      if (signal.aborted) return
      if (++this.errors === 3) {
        this.statusTarget.textContent = `Updates paused after 3 errors. Reload the page to start again. Last error: ${error.message}`
        this.pausedTarget.textContent = this.statusTarget.textContent
        return
      }
    }
    this.timer = setTimeout(() => this.tick(), 2000)
  }
}
