import { Controller } from "@hotwired/stimulus"

// Colors each <code class="language-..."> inside the element. Every page loads
// the controllers, so the library and the grammars in use load here.
export default class extends Controller {
  async connect() {
    // A cached page holds code that already has its colors.
    const blocks = [...this.element.querySelectorAll("code[class*=language-]:not([data-highlighted])")]
    if (!blocks.length) return

    const names = [...new Set(blocks.map((code) => code.className.match(/language-(\w+)/)[1]))]
    const [{ default: hljs }, ...grammars] = await Promise.all(["highlight", ...names.map((name) => `highlight-${name}`)].map((name) => import(name)))
    names.forEach((name, i) => hljs.registerLanguage(name, grammars[i].default))
    blocks.forEach((code) => hljs.highlightElement(code))
  }
}
