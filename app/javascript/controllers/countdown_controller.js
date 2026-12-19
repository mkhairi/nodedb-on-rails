import { Controller } from "@hotwired/stimulus"

// Counts the rate window down once a second. The server sent the seconds
// once. At zero the store holds a full budget again, and the next call
// starts a new window.
export default class extends Controller {
  static targets = ["seconds", "bar", "running", "done"]
  static values = { seconds: Number }

  connect() {
    this.left = this.secondsValue
    this.timer = setInterval(() => this.tick(), 1000)
  }

  disconnect() {
    clearInterval(this.timer)
  }

  tick() {
    this.left = Math.max(this.left - 1, 0)
    this.secondsTarget.textContent = this.left
    this.barTarget.value = this.left
    if (this.left > 0) return
    clearInterval(this.timer)
    this.runningTarget.hidden = true
    this.doneTarget.hidden = false
  }
}
