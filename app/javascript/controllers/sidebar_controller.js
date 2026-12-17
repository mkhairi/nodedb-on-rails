import { Controller } from "@hotwired/stimulus"

// Sidebar. Below 48rem Basecoat opens it as a drawer. On a desktop it
// collapses to its icons, and the browser keeps that choice. A script in the
// layout head restores the choice before first paint.
const KEY = "nodedb-sidebar"
const root = document.documentElement

export default class extends Controller {
  connect() {
    this.desktop = window.matchMedia("(width >= 48rem)")
    this.resized = () => setTimeout(() => this.sync())
    this.desktop.addEventListener("change", this.resized)
    this.sync()
  }

  disconnect() {
    this.desktop.removeEventListener("change", this.resized)
  }

  toggle() {
    if (!this.desktop.matches) return document.getElementById("sidebar").toggle()
    const mini = root.classList.toggle("sidebar-mini")
    try { localStorage.setItem(KEY, mini ? "mini" : "full") } catch {}
    this.sync()
  }

  // Basecoat writes the drawer state on the buttons: correct it. A page from
  // the Turbo cache can hold the closed drawer: open it.
  sync() {
    if (!this.desktop.matches) return
    const sidebar = document.getElementById("sidebar")
    if (sidebar?.open && sidebar.getAttribute("aria-hidden") === "true") sidebar.open()
    const expanded = String(!root.classList.contains("sidebar-mini"))
    this.element.querySelectorAll("button[aria-controls=sidebar]").forEach((button) => button.setAttribute("aria-expanded", expanded))
  }

  // A choice made in another tab.
  stored({ key, newValue }) {
    if (key !== KEY) return
    root.classList.toggle("sidebar-mini", newValue === "mini")
    this.sync()
  }
}
