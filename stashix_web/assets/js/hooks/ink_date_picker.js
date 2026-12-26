/*
 * SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

// InkDatePicker: the behaviour behind <.date_picker>.
//
// Opening, placement and dismissal come from InkMenu; this draws the month
// grid and handles picking. Dates are plain days ("2027-01-09"), kept as UTC
// midnights so no time zone or DST change can move them by a day.
//
// Expected markup inside the hook element (besides InkMenu's trigger/panel):
//   input[data-date-input]   hidden input carrying the value
//   [data-date-label]        trigger text
//   [data-date-month]        month heading (phx-update="ignore")
//   [data-date-nav]          previous/next month buttons, data-date-nav="-1|1"
//   [data-date-grid]         where the weeks go (phx-update="ignore")
// data-value, data-min, data-max and data-placeholder on the hook element.

import InkMenu from "./ink_menu"

const DAY = 86400000

const parse = (iso) => {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso || "")
  return m ? Date.UTC(+m[1], +m[2] - 1, +m[3]) : null
}
const iso = (t) => new Date(t).toISOString().slice(0, 10)
const todayUTC = () => {
  const d = new Date()
  return Date.UTC(d.getFullYear(), d.getMonth(), d.getDate())
}
const monthStart = (t) => {
  const d = new Date(t)
  return Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), 1)
}
const addMonths = (t, n) => {
  const d = new Date(t)
  const y = d.getUTCFullYear()
  const m = d.getUTCMonth() + n
  // Keep the day, clamped to the target month's length (31 Jan + 1 → 28 Feb).
  const last = new Date(Date.UTC(y, m + 1, 0)).getUTCDate()
  return Date.UTC(y, m, Math.min(d.getUTCDate(), last))
}

const lang = () => document.documentElement.lang || undefined
const fmt = (options) => {
  try {
    return new Intl.DateTimeFormat(lang(), {...options, timeZone: "UTC"})
  } catch (_) {
    return new Intl.DateTimeFormat(undefined, {...options, timeZone: "UTC"})
  }
}

// 1 = Monday … 7 = Sunday, from the page language; Monday when unknown.
const firstDayOfWeek = () => {
  try {
    const locale = new Intl.Locale(lang() || navigator.language)
    const info = locale.getWeekInfo?.() || locale.weekInfo
    return info?.firstDay || 1
  } catch (_) {
    return 1
  }
}

const InkDatePicker = {
  ...InkMenu,

  mounted() {
    this.input = this.el.querySelector("[data-date-input]")
    this.grid = this.el.querySelector("[data-date-grid]")
    this.monthLabel = this.el.querySelector("[data-date-month]")
    this.serverValue = this.el.dataset.value || ""
    this.value = this.serverValue

    // Registered before InkMenu's own panel listener, so a picked day is
    // stored before the menu closes.
    this.el.querySelector("[data-menu-panel]").addEventListener("click", (e) => {
      const nav = e.target.closest("[data-date-nav]")
      if (nav) return this.moveFocus(addMonths(this.focused, +nav.dataset.dateNav), false)
      const day = e.target.closest("[data-date]")
      if (day && !day.disabled) this.pick(day.dataset.date)
    })

    InkMenu.mounted.call(this)
  },

  updated() {
    if ((this.el.dataset.value || "") !== this.serverValue) {
      // The server changed the value: it wins.
      this.serverValue = this.el.dataset.value || ""
      this.value = this.serverValue
    }
    InkMenu.updated.call(this)
  },

  sync() {
    InkMenu.sync.call(this)
    if (this.input.value !== this.value) this.input.value = this.value
    const label = this.el.querySelector("[data-date-label]")
    const t = parse(this.value)
    label.textContent = t
      ? fmt({weekday: "short", day: "numeric", month: "short", year: "numeric"}).format(t)
      : this.el.dataset.placeholder || ""
    this.el.toggleAttribute("data-has-value", t !== null)
  },

  show(focus) {
    if (this.open) return
    this.focused = this.clamp(parse(this.value) ?? todayUTC())
    this.render()
    InkMenu.show.call(this, focus)
    // InkMenu focuses the picked day or the first one; start on the focused day.
    this.moveFocus(this.focused)
  },

  bounds() {
    return {min: parse(this.el.dataset.min), max: parse(this.el.dataset.max)}
  },

  clamp(t) {
    const {min, max} = this.bounds()
    if (min !== null && t < min) return min
    if (max !== null && t > max) return max
    return t
  },

  pick(value) {
    const changed = value !== this.value
    this.value = value
    this.sync()
    if (changed) {
      this.input.dispatchEvent(new Event("input", {bubbles: true}))
      this.input.dispatchEvent(new Event("change", {bubbles: true}))
    }
  },

  // Draws the month holding this.focused.
  render() {
    const start = monthStart(this.focused)
    const {min, max} = this.bounds()
    const today = todayUTC()
    const selected = parse(this.value)
    const first = firstDayOfWeek()

    this.monthLabel.textContent = fmt({month: "long", year: "numeric"}).format(start)
    const prev = this.el.querySelector('[data-date-nav="-1"]')
    const next = this.el.querySelector('[data-date-nav="1"]')
    prev.disabled = min !== null && start <= monthStart(min)
    next.disabled = max !== null && start >= monthStart(max)
    prev.classList.toggle("invisible", prev.disabled)
    next.classList.toggle("invisible", next.disabled)

    // getUTCDay: 0 = Sunday; shift so the locale's first day is column 0.
    const lead = (new Date(start).getUTCDay() - (first % 7) + 7) % 7
    const gridStart = start - lead * DAY
    const weekday = fmt({weekday: "short"})
    const full = fmt({dateStyle: "full"})
    const month = new Date(start).getUTCMonth()

    const table = document.createElement("table")
    table.setAttribute("role", "grid")
    table.setAttribute("aria-labelledby", this.monthLabel.id)
    table.className = "w-full border-collapse text-center"

    const head = table.createTHead().insertRow()
    for (let i = 0; i < 7; i++) {
      const th = document.createElement("th")
      th.scope = "col"
      th.className = "pb-1 text-[10px] font-bold tracking-[0.12em] uppercase text-muted"
      th.textContent = weekday.format(gridStart + i * DAY)
      head.appendChild(th)
    }

    const body = table.createTBody()
    for (let w = 0; w < 6; w++) {
      const row = body.insertRow()
      for (let d = 0; d < 7; d++) {
        const t = gridStart + (w * 7 + d) * DAY
        const cell = row.insertCell()
        cell.className = "p-0.5"
        if (new Date(t).getUTCMonth() !== month) continue

        const button = document.createElement("button")
        button.type = "button"
        button.dataset.date = iso(t)
        button.dataset.menuItem = ""
        button.textContent = new Date(t).getUTCDate()
        button.setAttribute("aria-label", full.format(t))
        button.tabIndex = t === this.focused ? 0 : -1
        button.disabled = (min !== null && t < min) || (max !== null && t > max)
        if (t === selected) {
          button.classList.add("is-active")
          button.setAttribute("aria-pressed", "true")
        }
        if (t === today) button.setAttribute("aria-current", "date")
        button.className +=
          " ink-date-day w-full h-9 rounded-sm text-sm tabular-nums text-fg-soft hover:text-fg hover:bg-fg/[0.06] focus:outline-none focus-visible:ring-2 focus-visible:ring-ink disabled:opacity-30 disabled:pointer-events-none transition-colors"
        cell.appendChild(button)
      }
    }

    this.grid.replaceChildren(table)
    if (this.open) this.place(this.side)
  },

  moveFocus(t, focusDay = true) {
    const target = this.clamp(t)
    const redraw = monthStart(target) !== monthStart(this.focused) || !this.grid.firstChild
    this.focused = target
    if (redraw) this.render()
    this.grid.querySelectorAll("[data-date]").forEach((b) => {
      b.tabIndex = b.dataset.date === iso(target) ? 0 : -1
    })
    if (focusDay) this.grid.querySelector(`[data-date="${iso(target)}"]`)?.focus()
  },

  // Arrows move by day and week, Page Up/Down by month (with Shift by year),
  // Home/End to the week's ends. The rest is InkMenu's (Escape, Tab).
  handleKey(e) {
    const onDay = e.target.closest?.("[data-date]")
    const weekPos = (new Date(this.focused).getUTCDay() - (firstDayOfWeek() % 7) + 7) % 7
    const moves = {
      ArrowLeft: () => this.focused - DAY,
      ArrowRight: () => this.focused + DAY,
      ArrowUp: () => this.focused - 7 * DAY,
      ArrowDown: () => this.focused + 7 * DAY,
      PageUp: () => addMonths(this.focused, e.shiftKey ? -12 : -1),
      PageDown: () => addMonths(this.focused, e.shiftKey ? 12 : 1),
      Home: () => this.focused - weekPos * DAY,
      End: () => this.focused + (6 - weekPos) * DAY,
    }

    if (onDay && moves[e.key]) {
      e.preventDefault()
      e.stopPropagation()
      this.moveFocus(moves[e.key]())
      return
    }
    if (e.key === "Escape" || e.key === "Tab") return InkMenu.handleKey.call(this, e)
    // Enter and Space press the focused button natively.
    e.stopPropagation()
  },
}

export default InkDatePicker
