import { Controller } from "@hotwired/stimulus"

// Split pages: a list pane, a divider, and a detail pane that a row click
// swaps. A script in the layout head restores the divider size before first
// paint, and application.js clears it from a cached page.
const KEY = "nodedb-split"
const root = document.documentElement

function size(value) {
  if (value >= 20 && value <= 50) root.style.setProperty("--split-size", value)
}

export default class extends Controller {
  connect() {
    this.current?.scrollIntoView({ block: "nearest" })
  }

  // The divider keeps its size.
  store({ target: divider }) {
    const value = divider.getAttribute("aria-valuenow")
    size(value)
    try { localStorage.setItem(KEY, value) } catch {}
  }

  // A double click resets it.
  reset() {
    root.style.removeProperty("--split-size")
    try { localStorage.removeItem(KEY) } catch {}
    this.element.setSize(Number(getComputedStyle(this.element).getPropertyValue("--resizable-size")))
  }

  // A click swaps only the detail pane, so mark the open row here and keep
  // the focus on something visible.
  frameLoaded({ target: frame }) {
    const last = this.current
    this.mark(null, new URL(frame.src, location).pathname)
    if (frame.contains(document.activeElement)) return // a form took the focus
    const close = frame.querySelector("[data-split-close]")
    if (!this.current && last?.offsetParent) last.focus()
    else if (close?.offsetParent && !document.getElementById("list-pane").offsetParent) close.focus()
    else if (document.activeElement === document.body && this.current) this.current.focus() // the link was in the old pane
  }

  // Marks the open row. A new page of the list comes without a mark.
  mark(_event, path = location.pathname) {
    this.rows.forEach((row) => {
      if (path === row.pathname || path === row.pathname + "/edit") row.setAttribute("aria-current", "page")
      else row.removeAttribute("aria-current")
    })
  }

  close(event) {
    if (event.key !== "Escape" || event.defaultPrevented || event.target.closest("input, textarea, select, dialog, .sidebar, .toaster")) return
    this.element.querySelector("#detail [data-split-close=esc]")?.click()
  }

  get rows() {
    return this.element.querySelectorAll("#list-pane a[data-turbo-frame=detail]")
  }

  get current() {
    return this.element.querySelector("#list-pane a[data-turbo-frame=detail][aria-current]")
  }
}
