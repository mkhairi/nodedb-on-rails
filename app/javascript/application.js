// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
// Basecoat first, as its deferred script ran before Turbo.
import "basecoat"
import "@hotwired/turbo-rails"
import "controllers"

// A cached page holds the divider size of its time, and Basecoat reads
// aria-valuenow before --resizable-size. The page that leaves can lack a
// split pane, so this hook is not in the split controller.
document.addEventListener("turbo:before-render", (event) => {
  event.detail.newBody.querySelector(".split > [role=separator]")?.removeAttribute("aria-valuenow")
  // A response holds its toasts in a stream template, so a toast in the
  // new body comes from a cached page.
  event.detail.newBody.querySelectorAll("#toaster > .toast").forEach((toast) => toast.remove())
})

// A cached page keeps the open attribute of a dialog, but not its modal state.
document.addEventListener("turbo:before-cache", () => {
  document.querySelectorAll("dialog[open]").forEach((dialog) => dialog.close())
})
