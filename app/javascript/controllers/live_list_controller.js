import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

// Each LIVE SELECT change replaces this element, so connect runs on each
// change. It re-reads the current page and morphs the list pane alone: the
// detail pane, and a form open in it, stay as they are. The focused input
// keeps what the reader typed. A newer change aborts an older fetch.
export default class extends Controller {
  static values = { change: Boolean }

  async connect() {
    if (!this.changeValue) return
    this.aborter = new AbortController()
    // The answer holds as many rows as the reader scrolled through.
    const rows = document.querySelectorAll("#list-pane a[data-turbo-frame=detail]").length
    const headers = { Accept: "text/html", "X-List-Rows": rows }
    try {
      // An error page (a 404 for a row deleted elsewhere) still renders the
      // split layout, so its list pane is current too.
      const response = await fetch(location.href, { headers, signal: this.aborter.signal })
      const page = new DOMParser().parseFromString(await response.text(), "text/html")
      const fresh = page.getElementById("list-pane")
      const pane = document.getElementById("list-pane")
      if (fresh && pane) Turbo.morphChildren(pane, fresh, { ignoreActiveValue: true })
    } catch (error) {
      if (error.name !== "AbortError") console.warn("live-list:", error)
    }
  }

  disconnect() {
    this.aborter?.abort()
  }
}
