import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

// Each LIVE SELECT change replaces this element, so connect runs once per
// change. It re-reads the current page and morphs the list pane alone: the
// detail pane, and a form open in it, stay as they are.
export default class extends Controller {
  static values = { change: Boolean }

  async connect() {
    if (!this.changeValue) return
    const response = await fetch(location.href, { headers: { Accept: "text/html" } })
    if (!response.ok) return
    const page = new DOMParser().parseFromString(await response.text(), "text/html")
    const fresh = page.getElementById("list-pane")
    const pane = document.getElementById("list-pane")
    if (fresh && pane) Turbo.morphChildren(pane, fresh)
  }
}
