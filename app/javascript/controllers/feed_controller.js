import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

// Refreshes the order feed every 2 s. A morph keeps the buttons in place, so
// a refresh does not take the focus or a half-done click away.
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

  async tick() {
    const { signal } = this.aborter
    try {
      if (!document.hidden) {
        const response = await fetch(this.urlValue, { signal: AbortSignal.any([signal, AbortSignal.timeout(10000)]) })
        const body = await response.text()
        signal.throwIfAborted()
        if (!response.ok) throw new Error(body)
        Turbo.renderStreamMessage(`<turbo-stream action="update" method="morph" target="feed"><template>${body}</template></turbo-stream>`)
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
