/*
 * SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

// Lightbox: zoom and pan for a <.lightbox> (a native <dialog> holding one or
// more pictures, each in a [data-lightbox-slide], opened with
// "stashix:show-modal").
//
//   wheel            zoom around the pointer
//   click / tap      2.5× at that spot, or back to fit when zoomed
//   pinch            zoom around the fingers, and pan as they move
//   drag             pan, once zoomed
//   + - 0            zoom in, out, back to fit
//   ← → / swipe / ‹ ›  previous, next picture (a swipe only when not zoomed)
//
// A click on the backdrop, Escape or the ✕ closes it; closing resets the zoom
// and goes back to the first picture. Clicks in [data-lightbox-ui] (the
// buttons, a caption's menu) are left alone. The shown picture's transform
// is translate(x, y) scale(s) about its centre.

const MAX = 8
const CLICK_ZOOM = 2.5
const STEP = 1.5
const MOVE_SLOP = 4
const SWIPE = 60

const Lightbox = {
  mounted() {
    const el = this.el
    this.index = 0
    this.show(0)
    this.pointers = new Map()
    this.s = 1
    this.x = 0
    this.y = 0
    this.moved = false
    this.pressedOn = null

    el.addEventListener("close", () => this.show(0))

    el.addEventListener(
      "wheel",
      (e) => {
        e.preventDefault()
        const scale = e.deltaMode === 1 ? 0.05 : 0.002
        this.zoomAt(e.clientX, e.clientY, this.s * Math.exp(-e.deltaY * scale))
      },
      { passive: false },
    )

    el.addEventListener("pointerdown", (e) => {
      this.pressedOn = e.target
      if (e.target.closest("[data-lightbox-close], [data-lightbox-ui]")) return
      if (this.pointers.size === 0) {
        this.moved = false
        this.travel = 0
        this.pinched = false
        this.start = { x: e.clientX, y: e.clientY }
      }
      this.pointers.set(e.pointerId, { x: e.clientX, y: e.clientY })
      try {
        el.setPointerCapture(e.pointerId)
      } catch {
        // The pointer is already gone.
      }
      if (this.pointers.size > 1) this.moved = this.pinched = true
      el.toggleAttribute("data-dragging", this.s > 1)
    })

    el.addEventListener("pointermove", (e) => {
      const last = this.pointers.get(e.pointerId)
      if (!last) return
      const before = [...this.pointers.values()]
      this.pointers.set(e.pointerId, { x: e.clientX, y: e.clientY })
      const after = [...this.pointers.values()]

      if (after.length >= 2) {
        const [a0, b0] = before
        const [a1, b1] = after
        const mid0 = midpoint(a0, b0)
        const mid1 = midpoint(a1, b1)
        const d0 = distance(a0, b0)
        const d1 = distance(a1, b1)
        if (d0 > 0) this.zoomAt(mid0.x, mid0.y, (this.s * d1) / d0)
        this.pan(mid1.x - mid0.x, mid1.y - mid0.y)
        return
      }

      const dx = e.clientX - last.x
      const dy = e.clientY - last.y
      this.travel += Math.abs(dx) + Math.abs(dy)
      if (this.travel > MOVE_SLOP) this.moved = true
      this.pan(dx, dy)
    })

    const release = (e) => {
      if (!this.pointers.delete(e.pointerId)) return
      if (this.pointers.size > 0) return
      el.removeAttribute("data-dragging")
      // A sideways swipe on the unzoomed picture turns to the next one.
      const dx = e.clientX - this.start.x
      const dy = e.clientY - this.start.y
      if (
        e.type === "pointerup" &&
        this.s <= 1 &&
        !this.pinched &&
        Math.abs(dx) > SWIPE &&
        Math.abs(dx) > 2 * Math.abs(dy)
      )
        this.step(dx < 0 ? 1 : -1)
    }
    el.addEventListener("pointerup", release)
    el.addEventListener("pointercancel", release)

    // Pointer capture retargets the click to the dialog, so go by where the
    // press began.
    el.addEventListener("click", (e) => {
      if (e.target.closest("[data-lightbox-close]")) return el.close()
      const step = e.target.closest("[data-lightbox-step]")
      if (step) return this.step(Number(step.dataset.lightboxStep))
      if (e.target.closest("[data-lightbox-ui]")) return
      if (this.moved) return
      if (this.pressedOn === this.img) {
        if (this.s > 1) this.reset(true)
        else this.zoomAt(e.clientX, e.clientY, CLICK_ZOOM, true)
      } else if (this.pressedOn === el) {
        el.close()
      }
    })

    el.addEventListener("keydown", (e) => {
      const { x: cx, y: cy } = this.restCentre()
      if (e.key === "+" || e.key === "=") this.zoomAt(cx, cy, this.s * STEP, true)
      else if (e.key === "-") this.zoomAt(cx, cy, this.s / STEP, true)
      else if (e.key === "0") this.reset(true)
      else if (e.key === "ArrowLeft" && this.slides.length > 1) this.step(-1)
      else if (e.key === "ArrowRight" && this.slides.length > 1) this.step(1)
      else return
      e.preventDefault()
    })
  },

  // A LiveView patch can add, drop or reorder slides: stay on the same one
  // (by its data-lightbox-slide key), else on one that exists.
  beforeUpdate() {
    this.shownKey = this.slides[this.index]?.dataset.lightboxSlide
  },

  updated() {
    const slides = [...this.el.querySelectorAll("[data-lightbox-slide]")]
    const same = slides.findIndex((slide) => slide.dataset.lightboxSlide === this.shownKey)
    this.show(same >= 0 ? same : Math.min(this.index, slides.length - 1))
  },

  step(by) {
    const n = this.slides.length
    if (n > 1) this.show((this.index + by + n) % n)
  },

  // Shows slide `i` (unzoomed) and hides the rest.
  show(i) {
    this.slides = [...this.el.querySelectorAll("[data-lightbox-slide]")]
    this.index = Math.max(i, 0)
    if (this.img) this.reset(false)
    this.slides.forEach((slide, j) => (slide.hidden = j !== this.index))
    this.img = this.slides[this.index]?.querySelector("img")
    this.reset(false)
  },

  // Zooms to `next`, keeping the screen point (px, py) still.
  zoomAt(px, py, next, animate = false) {
    next = Math.min(Math.max(next, 1), MAX)
    // Where the picture's centre sits unzoomed and unpanned.
    const { x: cx, y: cy } = this.restCentre()
    // The point under (px, py), relative to that centre, unscaled.
    const dx = (px - cx - this.x) / this.s
    const dy = (py - cy - this.y) / this.s
    this.s = next
    this.x = px - cx - next * dx
    this.y = py - cy - next * dy
    if (next === 1) this.x = this.y = 0
    this.clamp()
    this.apply(animate)
  },

  pan(dx, dy) {
    if (this.s <= 1) return
    this.x += dx
    this.y += dy
    this.clamp()
    this.apply(false)
  },

  // From layout, which a transform (or one mid-animation) does not change.
  restCentre() {
    const box = this.el.getBoundingClientRect()
    return {
      x: box.left + this.img.offsetLeft + this.img.offsetWidth / 2,
      y: box.top + this.img.offsetTop + this.img.offsetHeight / 2,
    }
  },

  // Keeps at least half the zoomed picture's width/height on the centre line.
  clamp() {
    const maxX = (this.img.offsetWidth * this.s) / 2
    const maxY = (this.img.offsetHeight * this.s) / 2
    this.x = Math.min(Math.max(this.x, -maxX), maxX)
    this.y = Math.min(Math.max(this.y, -maxY), maxY)
  },

  reset(animate) {
    this.s = 1
    this.x = 0
    this.y = 0
    this.apply(animate)
  },

  apply(animate) {
    if (!this.img) return
    this.img.style.transition = animate ? "transform 200ms ease" : "none"
    this.img.style.transform = `translate(${this.x}px, ${this.y}px) scale(${this.s})`
    this.el.toggleAttribute("data-zoomed", this.s > 1)
  },
}

const midpoint = (a, b) => ({ x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 })
const distance = (a, b) => Math.hypot(a.x - b.x, a.y - b.y)

export default Lightbox
