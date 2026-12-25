import { Controller } from "@hotwired/stimulus"

const CODE = "[class*=language-]"

// Colors each element with a class "language-...". It sits on the body, so it
// covers a page, a frame that loads later, and code that a morph changes. The
// library and the grammars in use load on the first code to color.
export default class extends Controller {
  connect() {
    this.color()
  }

  async color() {
    // A cached page holds code that already has its colors.
    const names = [...new Set(this.blocks.map((code) => code.className.match(/language-(\w+)/)[1]))]
    if (!names.length) return

    const [{ default: hljs }, ...grammars] = await Promise.all(["highlight", ...names.map((name) => `highlight-${name}`)].map((name) => import(name)))
    names.forEach((name, i) => hljs.registerLanguage(name, grammars[i].default))
    this.blocks.filter((code) => names.some((name) => code.classList.contains(`language-${name}`))).forEach((code) => hljs.highlightElement(code))
  }

  // The server sends plain code. A morph with the same code keeps the colors.
  keep(event) {
    const { target, detail: { newElement } } = event
    if (target.dataset.highlighted && target.textContent === newElement?.textContent) event.preventDefault()
  }

  recolor(event) {
    if (event.target.matches(CODE)) this.color()
  }

  get blocks() {
    return [...this.element.querySelectorAll(`${CODE}:not([data-highlighted])`)]
  }
}
