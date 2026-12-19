import { Controller } from "@hotwired/stimulus"

// Counts the rate window down to its reset. The server sends the seconds
// once. The deadline sits on the element, so a page from the Turbo cache
// and a throttled background tab still show the true time left.
export default class extends Controller {
  static targets = ["seconds", "bar", "running", "done"]
  static values = { seconds: Number }

  connect() {
    this.element.dataset.deadline ??= Date.now() + this.secondsValue * 1000
    this.tick()
    this.timer = setInterval(() => this.tick(), 1000)
  }

  disconnect() {
    clearInterval(this.timer)
  }

  tick() {
    const left = Math.max(Math.ceil((this.element.dataset.deadline - Date.now()) / 1000), 0)
    this.secondsTarget.textContent = left
    this.barTarget.value = left
    this.runningTarget.hidden = left === 0
    this.doneTarget.hidden = left > 0
    if (left === 0) clearInterval(this.timer)
  }
}
