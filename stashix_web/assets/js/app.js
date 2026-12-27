/*
 * SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import topbar from "../vendor/topbar"
import "../vendor/blurhash"
import InkMenu from "./hooks/ink_menu.js"
import InkDatePicker from "./hooks/ink_date_picker.js"
import InkDialog from "./hooks/ink_dialog.js"
import Shelf from "./hooks/shelf.js"
import LocalTime from "./hooks/local_time.js"
import ClampText from "./hooks/clamp_text.js"
import PdfReader from "./hooks/pdf_reader.js"
import EpubReader from "./hooks/epub_reader.js"
import ImageAnnotations from "./hooks/image_annotations.js"
import SortableList from "./hooks/sortable_list.js"
import BulkSelect from "./hooks/bulk_select.js"
import CardMenu from "./hooks/card_menu.js"
import Lightbox from "./hooks/lightbox.js"
import {exitReader} from "./reader_exit.js"

let Hooks = { InkMenu, InkDatePicker, InkDialog, Shelf, LocalTime, ClampText, PdfReader, EpubReader, ImageAnnotations, SortableList, BulkSelect, CardMenu, Lightbox }

// Below lg the sidebar is an off-canvas drawer. While closed it is `inert`, so
// its links are neither tabbable nor read out; from lg up it is always shown
// and never inert. Opening moves focus into it; closing (backdrop, Escape)
// returns focus to the toggle button.
Hooks.Sidebar = {
  mounted() {
    this.isOpen = false
    this.desktop = window.matchMedia('(min-width: 1024px)')
    this.onMediaChange = () => this.apply()
    this.desktop.addEventListener('change', this.onMediaChange)

    this.onKeydown = (e) => {
      if (e.key === 'Escape' && this.isOpen && !this.desktop.matches) {
        // A menu open inside the drawer handles Escape itself first.
        if (e.defaultPrevented) return
        window.closeSidebar()
      }
    }
    window.addEventListener('keydown', this.onKeydown)

    window.toggleSidebar = () => {
      this.isOpen = !this.isOpen
      this.apply()
      if (this.isOpen) this.focusFirst()
      else this.focusToggle()
    }
    window.closeSidebar = () => {
      if (!this.isOpen) return
      this.isOpen = false
      this.apply()
      this.focusToggle()
    }
    this.apply()
  },
  updated() {
    this.apply()
  },
  destroyed() {
    this.desktop.removeEventListener('change', this.onMediaChange)
    window.removeEventListener('keydown', this.onKeydown)
  },
  apply() {
    const backdrop = document.getElementById('sidebar-backdrop')
    const toggle = document.getElementById('sidebar-toggle')
    if (this.isOpen) {
      this.el.classList.remove('-translate-x-full')
      if (backdrop) backdrop.classList.remove('hidden')
    } else {
      this.el.classList.add('-translate-x-full')
      if (backdrop) backdrop.classList.add('hidden')
    }
    this.el.inert = !this.isOpen && !this.desktop.matches
    if (toggle) toggle.setAttribute('aria-expanded', String(this.isOpen))
  },
  focusFirst() {
    if (this.desktop.matches) return
    this.el.querySelector('a[href], button:not([disabled])')?.focus()
  },
  focusToggle() {
    const toggle = document.getElementById('sidebar-toggle')
    // Only pull focus back when it was in the drawer (or lost with it).
    const active = document.activeElement
    if (toggle && (!active || active === document.body || this.el.contains(active))) toggle.focus()
  }
}

// ECharts is ~1 MB and only the stats page draws charts, so it is split into
// its own chunk and fetched the first time a Chart hook mounts.
let echartsPromise = null
const loadECharts = () => {
  echartsPromise ||= import("../vendor/echarts.min").then((mod) => {
    return mod.init ? mod : mod.default
  })
  return echartsPromise
}

// Chart chrome in the display face; series colours come with each option.
// Colours may be CSS (`var(--color-muted)`, `color-mix(...)`) so charts follow
// the theme; resolveColors turns them into rgba before ECharts sees them.
const chartFont = { fontFamily: '"Big Shoulders Display", "Arial Narrow", sans-serif', fontWeight: 600, fontSize: 13 }
const inkTheme = () => ({
  textStyle: { fontFamily: "ui-sans-serif, system-ui, sans-serif" },
  categoryAxis: { axisLabel: chartFont, axisLine: { lineStyle: { color: "color-mix(in oklab, var(--color-fg) 20%, transparent)" } } },
  valueAxis: { axisLabel: chartFont },
  legend: { textStyle: { ...chartFont, color: "var(--color-fg-soft)" } },
  tooltip: {
    backgroundColor: "var(--color-surface)",
    borderColor: "color-mix(in oklab, var(--color-fg) 15%, transparent)",
    textStyle: { color: "var(--color-fg)" },
    extraCssText: "box-shadow: 4px 4px 0 0 var(--color-ink); border-radius: 6px;",
  },
})

// The computed value of a token can be oklch(), which zrender cannot parse, so
// paint it on a 1px canvas and read the pixel back as rgba.
let colorProbe = null
const cssColor = (value) => {
  if (!colorProbe) {
    const span = document.createElement("span")
    span.hidden = true
    const canvas = document.createElement("canvas")
    canvas.width = canvas.height = 1
    colorProbe = { span, ctx: canvas.getContext("2d", { willReadFrequently: true }) }
  }
  const { span, ctx } = colorProbe
  document.body.appendChild(span)
  span.style.color = value
  const computed = getComputedStyle(span).color
  span.remove()
  ctx.clearRect(0, 0, 1, 1)
  ctx.fillStyle = computed
  ctx.fillRect(0, 0, 1, 1)
  const [r, g, b, a] = ctx.getImageData(0, 0, 1, 1).data
  return `rgba(${r}, ${g}, ${b}, ${(a / 255).toFixed(3)})`
}

const resolveColors = (value) => {
  if (typeof value === "string") return /^(var|color-mix)\(/.test(value) ? cssColor(value) : value
  if (Array.isArray(value)) return value.map(resolveColors)
  if (value && typeof value === "object")
    return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, resolveColors(v)]))
  return value
}

Hooks.Chart = {
  mounted() {
    // Redraw when the theme changes, by choice or (on "system") by the OS.
    this.redraw = () => this.echartsLib && this.draw()
    this.media = window.matchMedia("(prefers-color-scheme: dark)")
    this.media.addEventListener("change", this.redraw)
    this.themeObserver = new MutationObserver(this.redraw)
    this.themeObserver.observe(document.documentElement, {attributes: true, attributeFilter: ["data-theme"]})

    loadECharts().then((echartsLib) => requestAnimationFrame(() => {
      if (this.destroyedAt) return
      this.echartsLib = echartsLib

      const ro = new ResizeObserver(() => this.chart?.resize())
      ro.observe(this.el)
      this.ro = ro

      this.draw()
    }))
  },

  draw() {
    requestAnimationFrame(() => {
      if (this.destroyedAt) return
      if (this.chart) this.chart.dispose()
      this.echartsLib.registerTheme("ink", resolveColors(inkTheme()))
      const chart = this.echartsLib.init(this.el, "ink", {renderer: "canvas"})
      this.chart = chart

      try {
        const option = JSON.parse(this.el.dataset.option || "{}")
        if (Object.keys(option).length > 0) chart.setOption(resolveColors(option))
      } catch (_) {}

      chart.on("click", (params) => {
        const link = params.data?.link
        if (link) window.liveSocket.pushHistoryState ? window.liveSocket.navigate(link) : (window.location.href = link)
      })
    })
  },

  destroyed() {
    this.destroyedAt = Date.now()
    this.media.removeEventListener("change", this.redraw)
    this.themeObserver.disconnect()
    if (this.ro) this.ro.disconnect()
    if (this.chart) this.chart.dispose()
  }
}

// Publisher names come from file metadata, so they are escaped before going
// into innerHTML.
const escapeHTML = (s) =>
  String(s).replace(/[&<>"']/g, (c) => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"})[c])

Hooks.PublisherSearch = {
  mounted() {
    this.publishers = JSON.parse(this.el.dataset.publishers || "[]")
    this.selectedIds = new Set(JSON.parse(this.el.dataset.selectedIds || "[]"))
    this.serverSelectedIds = this.el.dataset.selectedIds
    this.inputName = this.el.dataset.inputName
    this.dropdownEl = null
    this.badgesEl = this.el.querySelector(".pub-badges")
    this.input = this.el.querySelector("input[type=text]")

    this.renderBadges()
    this.syncHiddenInputs()

    this.input.addEventListener("input", () => {
      const q = this.input.value.trim()
      if (q === "") { this.closeDropdown(); return }
      this.renderDropdown(q)
    })
    this.input.addEventListener("focus", () => {
      if (this.input.value.trim()) this.renderDropdown(this.input.value.trim())
    })
    this.input.addEventListener("keydown", (e) => {
      if (e.key === "Enter") {
        e.preventDefault()
        const first = this.dropdownEl && this.dropdownEl.querySelector("button[data-pub-id]")
        if (first) first.click()
      } else if (e.key === "Escape") {
        this.closeDropdown()
      }
    })
    this.closeOutside = (e) => {
      if (!this.el.contains(e.target)) this.closeDropdown()
    }
    document.addEventListener("click", this.closeOutside)
  },

  updated() {
    // If the server pushed a new selection (e.g. after a push or save), re-sync.
    // User edits don't change data-selected-ids on the server so they're safe.
    if (this.el.dataset.selectedIds !== this.serverSelectedIds) {
      this.serverSelectedIds = this.el.dataset.selectedIds
      this.publishers = JSON.parse(this.el.dataset.publishers || "[]")
      this.selectedIds = new Set(JSON.parse(this.el.dataset.selectedIds || "[]"))
      this.renderBadges()
      this.syncHiddenInputs()
    }
    const val = this.input.value
    if (this.input.value !== val) this.input.value = val
  },

  destroyed() {
    document.removeEventListener("click", this.closeOutside)
    this.closeDropdown()
  },

  selectPublisher(id) {
    this.selectedIds.add(id)
    this.input.value = ""
    this.closeDropdown()
    this.renderBadges()
    this.syncHiddenInputs()
  },

  removePublisher(id) {
    this.selectedIds.delete(id)
    this.renderBadges()
    this.syncHiddenInputs()
    const q = this.input.value.trim()
    if (q) this.renderDropdown(q)
  },

  renderBadges() {
    if (!this.badgesEl) return
    const pub = (id) => this.publishers.find(p => p.id === id)
    this.badgesEl.innerHTML = [...this.selectedIds].map(id => {
      const p = pub(id)
      if (!p) return ""
      return `<span class="inline-flex items-center gap-1 pl-2 pr-1 py-0.5 rounded-full bg-violet-900/50 border border-violet-700/50 text-violet-300 text-xs">
        ${escapeHTML(p.name)}
        <button type="button" data-remove-id="${escapeHTML(id)}" aria-label="${escapeHTML((this.el.dataset.removeLabel || "%{name}").replace("%{name}", () => p.name))}" class="flex items-center justify-center w-3.5 h-3.5 rounded-full hover:bg-violet-700 text-violet-400 hover:text-white transition-colors ml-0.5">
          <svg xmlns="http://www.w3.org/2000/svg" width="10" height="10" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg>
        </button>
      </span>`
    }).join("")
    this.badgesEl.querySelectorAll("button[data-remove-id]").forEach(btn => {
      btn.addEventListener("click", (e) => {
        e.stopPropagation()
        this.removePublisher(btn.dataset.removeId)
      })
    })
    this.badgesEl.hidden = this.selectedIds.size === 0
  },

  syncHiddenInputs() {
    this.el.querySelectorAll("input[type=hidden]").forEach(el => el.remove())
    // Always emit at least one empty value so the key is present in form params
    const ids = this.selectedIds.size > 0 ? [...this.selectedIds] : [""]
    ids.forEach(val => {
      const inp = document.createElement("input")
      inp.type = "hidden"
      inp.name = this.inputName
      inp.value = val
      this.el.appendChild(inp)
    })
  },

  renderDropdown(q) {
    const lower = q.toLowerCase()
    const results = this.publishers
      .filter(p => !this.selectedIds.has(p.id) && p.name.toLowerCase().includes(lower))
      .slice(0, 8)

    if (!this.dropdownEl) {
      this.dropdownEl = document.createElement("div")
      this.dropdownEl.className =
        "absolute z-30 top-full left-0 right-0 mt-1 bg-gray-800 border border-gray-700 rounded-lg overflow-hidden shadow-xl"
      this.el.appendChild(this.dropdownEl)
    }

    if (results.length === 0) {
      this.dropdownEl.innerHTML =
        `<div class="px-3 py-2.5 text-sm text-gray-500">${escapeHTML(this.el.dataset.emptyLabel)}</div>`
    } else {
      this.dropdownEl.innerHTML = results.map((p, i) =>
        `<button type="button" data-pub-id="${escapeHTML(p.id)}" class="w-full text-left px-3 py-2 text-sm transition-colors ${i === 0 ? "bg-gray-700/60 text-white hover:bg-gray-700" : "text-gray-300 hover:bg-gray-700 hover:text-white"}">${escapeHTML(p.name)}</button>`
      ).join("")
      this.dropdownEl.querySelectorAll("button[data-pub-id]").forEach(btn => {
        btn.addEventListener("mousedown", (e) => e.preventDefault())
        btn.addEventListener("click", (e) => {
          e.stopPropagation()
          this.selectPublisher(btn.dataset.pubId)
        })
      })
    }
  },

  closeDropdown() {
    if (this.dropdownEl) { this.dropdownEl.remove(); this.dropdownEl = null }
  }
}

// Reads the current publisher selection from a PublisherSearch picker and pushes
// the IDs to the server so unsaved changes are included in the push preview/action.
Hooks.PushPublishers = {
  mounted() {
    this.el.addEventListener("click", () => {
      const picker = document.getElementById(this.el.dataset.pickerId)
      const ids = picker
        ? [...picker.querySelectorAll("input[type=hidden]")].map(el => el.value).filter(Boolean)
        : []
      this.pushEvent("open_push_publishers_dialog", { publisher_ids: ids })
    })
  }
}

// Copies the value of the input named by data-target. On success the button
// shows a check and a "Copied" bubble (data-copied-label, announced as a
// status) for a moment; when the browser refuses, the text is selected so
// Ctrl+C copies it. The server can trigger a copy with
// push_event("copy", %{id: button_id}) (a new share link).
const CHECK_ICON = '<svg class="inline-block align-middle w-4 h-4" aria-hidden="true" xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M20 6 9 17l-5-5"/></svg>'

Hooks.CopyValue = {
  mounted() {
    this.el.addEventListener("click", () => this.copy())
    this.el.addEventListener("stx:copy", () => this.copy())
  },
  async copy() {
    const input = document.getElementById(this.el.dataset.target)
    if (!input) return
    let ok = false
    try {
      await navigator.clipboard.writeText(input.value)
      ok = true
    } catch {
      try {
        input.select()
        ok = document.execCommand("copy")
      } catch { ok = false }
    }
    if (ok) this.showCopied()
    else if (input.type !== "hidden") { input.focus(); input.select() }
  },
  showCopied() {
    const el = this.el
    if (!el.dataset.copied) this.icon = el.innerHTML
    el.dataset.copied = "true"
    el.classList.add("relative", "text-success!")
    el.innerHTML = CHECK_ICON
    const label = el.dataset.copiedLabel
    if (label) {
      const bubble = document.createElement("span")
      bubble.setAttribute("role", "status")
      bubble.className = "absolute bottom-full left-1/2 -translate-x-1/2 mb-1.5 px-2 py-0.5 rounded-md bg-fg text-canvas text-xs font-medium whitespace-nowrap pointer-events-none"
      bubble.textContent = label
      el.appendChild(bubble)
    }
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.reset(), 1500)
  },
  reset() {
    if (!this.el.dataset.copied) return
    this.el.innerHTML = this.icon
    this.el.classList.remove("relative", "text-success!")
    delete this.el.dataset.copied
  },
  destroyed() { clearTimeout(this.timer) }
}

window.addEventListener("phx:copy", ({detail}) => {
  document.getElementById(detail.id)?.dispatchEvent(new Event("stx:copy"))
})

// Quick-search combobox (ARIA 1.2 pattern): focus stays in the input, the
// highlighted option is exposed via aria-activedescendant + aria-selected.
// aria-expanded is server-rendered; both client-owned attributes are kept out
// of LiveView patches with JS.ignore_attributes and re-synced on every patch.
Hooks.SearchNav = {
  mounted() {
    this.activeId = null

    this.onKeydown = (e) => {
      const items = this.options()
      const idx = items.findIndex(el => el.id === this.activeId)

      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        if (items.length === 0) return
        e.preventDefault()
        const next = e.key === 'ArrowDown'
          ? Math.min(idx + 1, items.length - 1)
          : Math.max(idx - 1, -1)
        this.setActive(items[next]?.id ?? null)
      } else if (e.key === 'Enter' && idx >= 0) {
        e.preventDefault()
        // click() so LiveView follows the navigate link without a full reload
        items[idx].click()
      } else if (e.key === 'Escape') {
        if (this.el.getAttribute('aria-expanded') === 'true') {
          // Close the list but keep focus and text. preventDefault stops the
          // native type=search clear; the keyup must not reach phx-keyup, or
          // the unchanged text would search again and reopen the list.
          e.preventDefault()
          this.setActive(null)
          this.swallowEscapeUp = true
          this.pushEvent('navbar_search_clear', {})
        } else if (this.el.value === '') {
          this.el.blur()
        }
        // closed with text: the browser clears it, keyup sends the empty query
      } else {
        this.setActive(null)
      }
    }

    this.onGlobalKeydown = (e) => {
      if ((e.metaKey || e.ctrlKey) && e.key === 'k') {
        e.preventDefault()
        // A page can claim the shortcut for its own search box (e.g. /search)
        const target = document.querySelector('[data-ctrl-k-target]') || this.el
        if (document.activeElement === target) {
          target.blur()
        } else {
          target.focus()
          target.select()
        }
      }
    }

    // The results list is patched as a sibling of the input, which doesn't
    // fire updated() here, so watch it to drop a highlight that vanished.
    this.observer = new MutationObserver(() => this.sync())
    if (this.el.parentElement) {
      this.observer.observe(this.el.parentElement, { childList: true, subtree: true })
    }

    this.onKeyup = (e) => {
      if (e.key === 'Escape' && this.swallowEscapeUp) {
        this.swallowEscapeUp = false
        e.stopPropagation()
      }
    }

    this.el.addEventListener('keydown', this.onKeydown)
    this.el.addEventListener('keyup', this.onKeyup)
    window.addEventListener('keydown', this.onGlobalKeydown)
  },

  updated() { this.sync() },

  destroyed() {
    this.observer?.disconnect()
    this.el.removeEventListener('keydown', this.onKeydown)
    this.el.removeEventListener('keyup', this.onKeyup)
    window.removeEventListener('keydown', this.onGlobalKeydown)
  },

  options() {
    return Array.from(this.el.parentElement?.querySelectorAll('a[data-result]') ?? [])
  },

  setActive(id) {
    this.activeId = id
    const active = this.sync()
    if (active) active.scrollIntoView({ block: 'nearest' })
  },

  // Re-apply the highlight to the current DOM; returns the active option.
  sync() {
    const items = this.options()
    const active = items.find(el => el.id === this.activeId) ?? null
    if (!active) this.activeId = null
    items.forEach(el => {
      const selected = String(el === active)
      if (el.getAttribute('aria-selected') !== selected) el.setAttribute('aria-selected', selected)
    })
    if (active) {
      if (this.el.getAttribute('aria-activedescendant') !== active.id) {
        this.el.setAttribute('aria-activedescendant', active.id)
      }
    } else if (this.el.hasAttribute('aria-activedescendant')) {
      this.el.removeAttribute('aria-activedescendant')
    }
    return active
  }
}

// Keyboard navigation + click-outside for the server-rendered creator picker
// on the search page. Options are buttons marked [data-option].
Hooks.CreatorCombobox = {
  mounted() {
    this.activeIndex = -1
    this.input = this.el.querySelector("input[type=text]")

    this.onKeydown = (e) => {
      const options = this.options()

      if (e.key === "ArrowDown" || e.key === "ArrowUp") {
        if (options.length === 0) return
        e.preventDefault()
        const next = e.key === "ArrowDown"
          ? Math.min(this.activeIndex + 1, options.length - 1)
          : Math.max(this.activeIndex - 1, 0)
        this.setActive(next)
      } else if (e.key === "Enter") {
        // never submit the surrounding filter form from here
        e.preventDefault()
        const target = options[this.activeIndex] || options[0]
        if (target) target.click()
      } else if (e.key === "Escape") {
        this.close()
      }
    }

    this.onClickOutside = (e) => {
      if (!this.el.contains(e.target) && this.isOpen()) this.close()
    }

    // After picking, clear the box and keep focus so the next creator can be
    // typed straight away (LiveView won't overwrite a focused input's value).
    this.onPick = (e) => {
      if (!e.target.closest("[data-option]")) return
      this.activeIndex = -1
      this.input.value = ""
      this.input.focus()
    }

    this.input.addEventListener("keydown", this.onKeydown)
    this.el.addEventListener("click", this.onPick)
    document.addEventListener("click", this.onClickOutside)
  },

  updated() {
    // suggestions were re-rendered; restore highlight if still in range
    this.input = this.el.querySelector("input[type=text]")
    this.input.removeEventListener("keydown", this.onKeydown)
    this.input.addEventListener("keydown", this.onKeydown)
    const options = this.options()
    this.setActive(this.activeIndex < options.length ? this.activeIndex : -1)
  },

  destroyed() {
    document.removeEventListener("click", this.onClickOutside)
  },

  options() {
    return Array.from(this.el.querySelectorAll("[data-option]"))
  },

  isOpen() {
    return this.el.querySelector("[role=listbox]") !== null
  },

  close() {
    this.activeIndex = -1
    this.input.value = ""
    this.pushEvent("close_creator_suggestions", {})
  },

  setActive(idx) {
    this.options().forEach((el, i) => {
      if (i === idx) {
        el.setAttribute("data-active", "")
        el.setAttribute("aria-selected", "true")
        el.scrollIntoView({ block: "nearest" })
      } else {
        el.removeAttribute("data-active")
        el.removeAttribute("aria-selected")
      }
    })
    this.activeIndex = idx
  }
}

// Two-handle year slider over the release-year histogram on the search page.
// Handles snap to years that have books; bars/label update live while
// dragging and "set_years" is pushed on release (null = no bound).
// Picks the server-rendered plural form for n (see StashixWeb.Format.plural_table/1).
const pluralize = ({forms, index}, n) =>
  forms[index[n < 200 ? n : 100 + (n % 100)]].replace("%{count}", n)

Hooks.YearRange = {
  mounted() {
    this.read()

    this.onInput = (e) => {
      const thumb = e.target.dataset.thumb
      if (!thumb) return
      // keep the surrounding filter form from treating this as a change
      e.stopPropagation()
      let v = this.snap(+e.target.value)
      if (thumb === "lo") v = Math.min(v, +this.hi.value)
      else v = Math.max(v, +this.lo.value)
      e.target.value = v
      this.render()
    }

    this.onChange = (e) => {
      if (!e.target.dataset.thumb) return
      e.stopPropagation()
      const lo = +this.lo.value, hi = +this.hi.value
      if (lo === this.from && hi === this.to) return
      this.from = lo
      this.to = hi
      this.pushEvent("set_years", {
        from: lo === this.min ? null : String(lo),
        to: hi === this.max ? null : String(hi)
      })
    }

    this.el.addEventListener("input", this.onInput)
    this.el.addEventListener("change", this.onChange)
  },

  updated() {
    this.read()
  },

  read() {
    this.years = JSON.parse(this.el.dataset.years)
    this.counts = JSON.parse(this.el.dataset.counts)
    this.min = +this.el.dataset.min
    this.max = +this.el.dataset.max
    this.books = JSON.parse(this.el.dataset.books)
    this.lo = this.el.querySelector("[data-thumb=lo]")
    this.hi = this.el.querySelector("[data-thumb=hi]")
    this.from = +this.lo.value
    this.to = +this.hi.value
    this.render()
  },

  // nearest year that actually has books
  snap(v) {
    return this.years.reduce((best, y) => Math.abs(y - v) < Math.abs(best - v) ? y : best)
  },

  render() {
    const lo = +this.lo.value, hi = +this.hi.value
    const span = Math.max(this.max - this.min, 1)
    let total = 0

    this.el.querySelectorAll("[data-bar]").forEach(bar => {
      const y = +bar.dataset.year
      const active = y >= lo && y <= hi && this.counts[y]
      bar.toggleAttribute("data-active", !!active)
      if (active) total += this.counts[y]
    })

    const track = this.el.querySelector("[data-track]")
    track.style.left = `${(lo - this.min) / span * 100}%`
    track.style.right = `${(this.max - hi) / span * 100}%`

    this.el.querySelector("[data-label]").textContent =
      lo === this.min && hi === this.max ? this.el.dataset.anyYear : `${lo} – ${hi}`
    this.el.querySelector("[data-total]").textContent = pluralize(this.books, total)

    // when both handles sit at the top end, keep the low one grabbable
    this.lo.style.zIndex = lo > this.min + span / 2 ? 3 : 1
    this.hi.style.zIndex = 2
  }
}

// Cross-fades the blurred cover wash behind a page header when its source
// changes (the search page swaps it to the top hit as results change). The
// element is phx-update="ignore"; only data-src is patched by the server.
Hooks.BackdropFade = {
  mounted() {
    this.show(this.el.dataset.src)
  },

  updated() {
    if ((this.el.dataset.src || "") !== this.src) this.show(this.el.dataset.src)
  },

  show(src) {
    this.src = src || ""
    const old = Array.from(this.el.children)
    const fadeOut = () => old.forEach(img => {
      img.classList.add("is-hidden")
      setTimeout(() => img.remove(), 650)
    })
    if (!src) return fadeOut()

    const img = new Image()
    img.alt = ""
    img.className = "backdrop-layer is-hidden w-full h-full object-cover"
    img.onload = () => {
      // a newer cover was requested while this one loaded
      if (this.src !== src) return
      requestAnimationFrame(() => img.classList.remove("is-hidden"))
      fadeOut()
    }
    img.onerror = () => {
      img.remove()
      if (this.src === src) fadeOut()
    }
    this.el.appendChild(img)
    img.src = src
  }
}

// Paints a canvas with its data-blurhash, e.g. as a tinted backdrop
Hooks.Blurhash = {
  mounted() { this.paint() },
  updated() { this.paint() },
  paint() {
    try { window.decodeBlurhash(this.el.dataset.blurhash, this.el) } catch (_) {}
  }
}

Hooks.CoverImage = {
  mounted() {
    const hash = this.el.dataset.blurhash
    const canvasId = this.el.dataset.canvasId
    this.canvas = canvasId ? document.getElementById(canvasId) : null

    if (hash && this.canvas) {
      try { window.decodeBlurhash(hash, this.canvas) } catch (_) {}
    }

    this.el.style.opacity = '0'
    this.el.style.transition = 'opacity 0.3s ease'

    const reveal = () => {
      this.el.style.opacity = '1'
      if (this.canvas) {
        this.canvas.style.transition = 'opacity 0.3s ease'
        this.canvas.style.opacity = '0'
        const c = this.canvas
        setTimeout(() => { if (c.parentNode) c.parentNode.removeChild(c) }, 350)
        this.canvas = null
      }
    }

    if (this.el.complete && this.el.naturalWidth > 0) {
      reveal()
    } else {
      this.el.addEventListener('load', reveal, { once: true })
      this.el.addEventListener('error', () => {
        this.el.style.opacity = '1'
        if (this.canvas) this.canvas.style.opacity = '0'
      }, { once: true })
    }
  },

  destroyed() {
    if (this.canvas && this.canvas.parentNode) {
      this.canvas.parentNode.removeChild(this.canvas)
    }
  }
}

// The server's fit styles are only a first guess: a percentage width inside a
// shrink-to-fit wrapper resolves against the page's own natural size, so "fit
// width" never got wider than the image and "fit page" never scaled a small
// page up. Once a page has loaded, size it in pixels from the reading area.
Hooks.PageImage = {
  mounted() {
    this.spinner = this.el.previousElementSibling
    this.el.addEventListener('load', () => this.reveal())
    this.el.addEventListener('error', () => this.reveal())
    this.onResize = () => this.fit()
    window.addEventListener('resize', this.onResize)
    if (this.el.complete && this.el.naturalWidth > 0) {
      this.reveal()
    } else {
      this.hide()
    }
  },
  // Every patch puts the server's style back, so refit straight away. On a
  // page turn the browser keeps painting the old page until the new one has
  // loaded: hide it at once rather than fading it out at the server's size.
  updated() {
    if (this.el.complete && this.el.naturalWidth > 0) {
      this.reveal()
    } else {
      this.hide()
    }
  },
  destroyed() {
    window.removeEventListener('resize', this.onResize)
  },
  hide() {
    this.el.style.transition = 'none'
    this.el.style.opacity = '0'
    if (this.spinner) this.spinner.style.display = 'flex'
  },
  reveal() {
    this.fit()
    this.el.style.transition = 'opacity 0.15s ease'
    this.el.style.opacity = '1'
    if (this.spinner) this.spinner.style.display = 'none'
  },
  fit() {
    const img = this.el
    const area = document.getElementById('reading-area')
    if (!area || !img.naturalWidth || !img.naturalHeight) return
    const width = area.clientWidth * (img.dataset.half ? 0.5 : 1)
    const height = area.clientHeight
    const ratio = img.naturalWidth / img.naturalHeight
    let w
    switch (img.dataset.fit) {
      case 'width': w = width; break
      case 'height': w = height * ratio; break
      default: w = Math.min(width, height * ratio)
    }
    Object.assign(img.style, {
      width: `${w}px`, height: `${w / ratio}px`, maxWidth: 'none', maxHeight: 'none'
    })
  }
}

Hooks.PageSlider = {
  // The track fill is a CSS gradient stopping at --fill. The server renders it,
  // but it has to follow the thumb while dragging, before any event is pushed.
  paint() {
    const max = Number(this.el.max) || 0
    const fill = max > 0 ? (Number(this.el.value) / max) * 100 : 100
    this.el.style.setProperty("--fill", `${fill}%`)
    // "Page N of M" for screen readers, following the thumb the same way.
    const text = this.el.dataset.valuetext
    if (text) this.el.setAttribute("aria-valuetext", text.replace("__PAGE__", Number(this.el.value) + 1))
  },
  mounted() {
    this.isDragging = false
    this.el.addEventListener('input', () => this.paint())
    this.el.addEventListener('pointerdown', () => { this.isDragging = true })
    this.el.addEventListener('change', (e) => {
      this.isDragging = false
      this.pushEvent("goto_page", {page: e.target.value})
    })
    // Safety net: clear flag if pointer leaves without firing change
    this.el.addEventListener('pointercancel', () => { this.isDragging = false })
  },
  updated() {
    // Only sync server value when user isn't dragging
    if (!this.isDragging) {
      this.el.value = this.el.getAttribute('value')
    }
    this.paint()
  }
}

Hooks.ReaderKeyboard = {
  mounted() {
    this.handleEvent("reader:exit", ({to}) => exitReader(this, to))
    this.handleKey = (e) => {
      if (e.target.tagName === "INPUT" || e.target.tagName === "TEXTAREA") return
      // Webtoon strip: up/down scroll by a screen, left/right still jump a page.
      const strip = document.getElementById("webtoon-area")
      const scrollKeys = {ArrowDown: 1, PageDown: 1, " ": e.shiftKey ? -1 : 1, ArrowUp: -1, PageUp: -1}
      if (strip && e.key in scrollKeys) {
        e.preventDefault()
        strip.scrollBy({top: scrollKeys[e.key] * strip.clientHeight * 0.85, behavior: "smooth"})
        return
      }
      if (e.key === "ArrowRight" || e.key === "ArrowDown" || e.key === " ") {
        e.preventDefault()
        this.pushEvent("next_page", {})
      } else if (e.key === "ArrowLeft" || e.key === "ArrowUp") {
        e.preventDefault()
        this.pushEvent("prev_page", {})
      } else if (e.key === "+" || e.key === "=") {
        e.preventDefault()
        window.dispatchEvent(new CustomEvent("reader:zoom-in"))
      } else if (e.key === "-") {
        e.preventDefault()
        window.dispatchEvent(new CustomEvent("reader:zoom-out"))
      } else if (e.key === "0") {
        window.dispatchEvent(new CustomEvent("reader:zoom-reset"))
      }
    }
    window.addEventListener("keydown", this.handleKey)
  },
  destroyed() {
    window.removeEventListener("keydown", this.handleKey)
  }
}

// Webtoon strip: one long column of pages scrolled natively.
//
// The server only learns where the reader is from here: the page crossing the
// reading line goes out as "scroll_page" (it drives the counter, scrubber and
// saved progress), the end spacer coming into view as "scroll_end". Page jumps
// (scrubber, arrow keys) come back the other way as "reader:scroll-to".
const READING_LINE = 0.4   // fraction of the viewport height that "is" the page
const SCROLL_REPORT_MS = 150
const BAR_HIDE_PX = 48     // scrolled down this far in one go tucks the bars away

Hooks.ReaderScroll = {
  mounted() {
    this.strip = this.el.querySelector("#webtoon-strip")
    this.endEl = this.el.querySelector("#webtoon-end")
    this.page = Number(this.el.dataset.start) || 0
    this.reportTimer = null
    this.frame = null
    this.lastTop = 0
    this.travel = 0

    this.handleEvent("reader:scroll-to", ({page}) => this.scrollToPage(page))

    this.onScroll = () => {
      if (this.frame === null) this.frame = requestAnimationFrame(() => this.scrolled())
    }
    this.onClick = (e) => {
      if (e.target.closest("button, a, input")) return
      this.pushEvent("toggle_overlay", {})
    }
    this.el.addEventListener("scroll", this.onScroll, {passive: true})
    this.el.addEventListener("click", this.onClick)

    // Shown once the spacer is mostly on screen, i.e. the last page is behind us.
    this.endObserver = new IntersectionObserver(([entry]) => {
      this.pushEvent("scroll_end", {visible: entry.isIntersecting})
    }, {root: this.el, threshold: 0.6})
    this.endObserver.observe(this.endEl)

    this.scrollToPage(this.page)
  },

  destroyed() {
    this.el.removeEventListener("scroll", this.onScroll)
    this.el.removeEventListener("click", this.onClick)
    this.endObserver.disconnect()
    clearTimeout(this.reportTimer)
    if (this.frame !== null) cancelAnimationFrame(this.frame)
  },

  pages() {
    return this.strip.children
  },

  scrollToPage(page) {
    const target = page === "end" ? this.endEl : this.pages()[page]
    if (!target) return
    this.el.scrollTop = target.offsetTop
    // A jump is not the reader scrolling down: keep the bars where they are.
    this.lastTop = this.el.scrollTop
  },

  scrolled() {
    this.frame = null
    const top = this.el.scrollTop

    // Bars hide on a deliberate scroll down and come back on any scroll up.
    const delta = top - this.lastTop
    this.lastTop = top
    this.travel = delta > 0 ? Math.max(this.travel, 0) + delta : 0
    const barsShown = this.el.dataset.overlay === "true"
    if (barsShown && this.travel > BAR_HIDE_PX) {
      this.pushEvent("set_overlay", {visible: false})
      this.el.dataset.overlay = "false"
    } else if (!barsShown && delta < -8) {
      this.pushEvent("set_overlay", {visible: true})
      this.el.dataset.overlay = "true"
    }

    const page = this.pageAt(top + this.el.clientHeight * READING_LINE)
    if (page !== this.page) {
      this.page = page
      clearTimeout(this.reportTimer)
      this.reportTimer = setTimeout(() => this.pushEvent("scroll_page", {page: this.page}), SCROLL_REPORT_MS)
    }
  },

  // Last page whose top edge sits above y (binary search: the strip is sorted).
  pageAt(y) {
    const pages = this.pages()
    let lo = 0, hi = pages.length - 1
    while (lo < hi) {
      const mid = (lo + hi + 1) >> 1
      if (pages[mid].offsetTop <= y) lo = mid
      else hi = mid - 1
    }
    return lo
  }
}

// Reader zoom / pan / navigation.
//
// Everything the reading area does with a pointer is handled here, on the
// Pointer Events API alone. The zones carry `data-action` instead of
// `phx-click` so LiveView never sees these interactions -- the hook decides
// whether a gesture was a tap (navigate / toggle overlay), a double tap (fit
// the page to the screen width), a triple tap (actual size), a drag (pan) or a
// pinch, and pushes the event itself. One code path, no synthetic mouse events
// to second-guess.
const TAP_MS = 260      // how long the overlay toggle waits for a second tap
const DBLTAP_MS = 500   // taps this far apart still chain into a double / triple tap
const TAP_SLOP = 10     // px of movement still counted as a tap
const DBLTAP_SLOP = 40  // px between two taps for them to count as a double tap
const MIN_ZOOM = 1
const MAX_ZOOM = 5
const ZOOMED = 1.01     // above this we consider the view zoomed in
const FALLBACK_ZOOM = 2 // double tap when the page already fills the width
const ZONE_SIDE = 22        // % width of each nav zone; the rest is the centre
const ZONE_SIDE_ZOOMED = 12 // nav zones give way to panning once zoomed in

Hooks.ReaderZoom = {
  mounted() {
    // Set `window.READER_DEBUG = true` in the console to trace gestures.
    this.debug = (...a) => { if (window.READER_DEBUG) console.log("[zoom]", ...a) }
    // A second hook on the same element would fight this one over the
    // transform. That should be impossible, but it happened once already
    // (duplicate app.js from a nested document), so make it loud.
    if (this.el.__readerZoom) {
      console.warn("ReaderZoom mounted twice on the same element -- zoom will fight itself")
    }
    this.el.__readerZoom = this

    this.zoom = 1
    this.panX = 0
    this.panY = 0
    this.pointers = new Map()   // pointerId -> {x, y}
    this.gesture = null         // "pan" | "pinch" | null
    this.pinch = null
    this.tapTimer = null
    this.pendingAction = null
    this.lastTapAt = 0
    this.lastTapX = 0
    this.lastTapY = 0
    this.tapCount = 0
    this.lastPageSrc = this.currentPageSrc()

    this.onPointerDown  = (e) => this.pointerDown(e)
    this.onPointerMove  = (e) => this.pointerMove(e)
    this.onPointerUp    = (e) => this.pointerUp(e)
    this.onWheel        = (e) => this.wheel(e)
    this.onGesture      = (e) => e.preventDefault()  // Safari native pinch
    this.onZoomIn       = () => this.zoomBy(1.25)
    this.onZoomOut      = () => this.zoomBy(1 / 1.25)
    this.onZoomReset    = () => this.setZoom(1)

    this.el.addEventListener("pointerdown",   this.onPointerDown)
    this.el.addEventListener("pointermove",   this.onPointerMove)
    this.el.addEventListener("pointerup",     this.onPointerUp)
    this.el.addEventListener("pointercancel", this.onPointerUp)
    this.el.addEventListener("wheel",         this.onWheel,   {passive: false})
    this.el.addEventListener("gesturestart",  this.onGesture, {passive: false})
    this.el.addEventListener("gesturechange", this.onGesture, {passive: false})
    this.el.addEventListener("gestureend",    this.onGesture, {passive: false})
    window.addEventListener("reader:zoom-in",    this.onZoomIn)
    window.addEventListener("reader:zoom-out",   this.onZoomOut)
    window.addEventListener("reader:zoom-reset", this.onZoomReset)

    this.render()
  },

  // LiveView morphdoms the whole reader on every patch, which strips the
  // inline styles we set. This runs after the patch, so re-assert them.
  updated() {
    const src = this.currentPageSrc()
    this.debug("updated", {zoom: this.zoom, pageChanged: !!src && src !== this.lastPageSrc})
    if (src && src !== this.lastPageSrc) {
      this.lastPageSrc = src
      this.zoom = 1
      this.panX = 0
      this.panY = 0
    }
    this.render()
  },

  destroyed() {
    this.clearTap()
    this.el.removeEventListener("pointerdown",   this.onPointerDown)
    this.el.removeEventListener("pointermove",   this.onPointerMove)
    this.el.removeEventListener("pointerup",     this.onPointerUp)
    this.el.removeEventListener("pointercancel", this.onPointerUp)
    this.el.removeEventListener("wheel",         this.onWheel)
    this.el.removeEventListener("gesturestart",  this.onGesture)
    this.el.removeEventListener("gesturechange", this.onGesture)
    this.el.removeEventListener("gestureend",    this.onGesture)
    window.removeEventListener("reader:zoom-in",    this.onZoomIn)
    window.removeEventListener("reader:zoom-out",   this.onZoomOut)
    window.removeEventListener("reader:zoom-reset", this.onZoomReset)
    if (this.el.__readerZoom === this) delete this.el.__readerZoom
  },

  // --- gesture handling ----------------------------------------------------

  pointerDown(e) {
    if (e.pointerType === "mouse" && e.button !== 0) return
    // The zoom controls live inside the reading area; capturing their pointer
    // here would swallow their clicks.
    if (e.target.closest("button, a, input, select, textarea")) return
    const zone = e.target.closest(".reader-click-zone")
    this.pointers.set(e.pointerId, {x: e.clientX, y: e.clientY})
    try { this.el.setPointerCapture(e.pointerId) } catch (_) {}

    if (this.pointers.size === 1) {
      this.start = {
        x: e.clientX, y: e.clientY,
        panX: this.panX, panY: this.panY,
        action: zone && zone.dataset.action,
        moved: false
      }
      this.gesture = null
    } else if (this.pointers.size === 2) {
      // A second finger cancels any tap in flight and starts a pinch.
      this.clearTap()
      if (this.start) this.start.moved = true
      this.gesture = "pinch"
      this.pinch = {dist: this.spread(), zoom: this.zoom}
      this.debug("pinch start", this.pinch)
    }
  },

  pointerMove(e) {
    const p = this.pointers.get(e.pointerId)
    if (!p) return
    p.x = e.clientX
    p.y = e.clientY

    if (this.gesture === "pinch" && this.pointers.size >= 2) {
      e.preventDefault()
      const dist = this.spread()
      if (this.pinch.dist > 0) {
        const mid = this.midpoint()
        this.setZoom(this.pinch.zoom * (dist / this.pinch.dist), mid.x, mid.y)
      }
      return
    }
    if (this.pointers.size !== 1 || !this.start) return

    const dx = e.clientX - this.start.x
    const dy = e.clientY - this.start.y
    if (!this.start.moved && Math.hypot(dx, dy) > TAP_SLOP) {
      this.start.moved = true
      // Only drag-to-pan when there is something to pan.
      if (this.zoom > ZOOMED) this.gesture = "pan"
    }
    if (this.gesture === "pan") {
      e.preventDefault()
      this.panX = this.start.panX + dx / this.zoom
      this.panY = this.start.panY + dy / this.zoom
      this.render()
    }
  },

  pointerUp(e) {
    if (!this.pointers.has(e.pointerId)) return
    this.pointers.delete(e.pointerId)
    try { this.el.releasePointerCapture(e.pointerId) } catch (_) {}

    if (this.pointers.size < 2 && this.gesture === "pinch") {
      this.pinch = null
      this.gesture = null
      // Remaining finger must not turn into a tap or a pan jump.
      this.pointers.clear()
      this.start = null
      return
    }
    if (this.pointers.size > 0) return

    const start = this.start
    this.start = null
    this.gesture = null
    if (!start || start.moved || e.type === "pointercancel") return
    this.tap(e.clientX, e.clientY, start.action)
  },

  tap(x, y, action) {
    const now = Date.now()
    const near = Math.abs(x - this.lastTapX) < DBLTAP_SLOP &&
                 Math.abs(y - this.lastTapY) < DBLTAP_SLOP
    // Deliberately independent of the TAP_MS timer: system double-click speed
    // is commonly ~500ms, so the second tap regularly lands after the first
    // has already fired. Falling back to "single tap" there is what made
    // double tap look dead.
    const chained = near && this.lastTapAt > 0 && now - this.lastTapAt < DBLTAP_MS

    if (chained && this.tapCount === 2) {
      // Third tap: whatever the double tap did, land on actual size.
      this.lastTapAt = 0
      this.tapCount = 0
      this.debug("triple tap -> actual size", {x, y, zoom: this.zoom})
      this.zoomToActualSize(x, y)
      return
    }

    if (chained) {
      const stillPending = this.tapTimer !== null
      this.clearTap()
      // If the first tap's action already went out, undo it. Only the overlay
      // toggle is ever deferred, and it is its own inverse.
      if (!stillPending && this.pendingAction) this.pushEvent(this.pendingAction, {})
      this.pendingAction = null
      // Keep the chain open so a third tap can follow.
      this.lastTapAt = now
      this.lastTapX = x
      this.lastTapY = y
      this.tapCount = 2
      this.debug("double tap -> zoom toggle", {x, y, zoom: this.zoom, stillPending})
      this.toggleZoom(x, y)
      return
    }

    this.lastTapAt = now
    this.lastTapX = x
    this.lastTapY = y
    this.tapCount = 1

    // Page turns fire on the spot -- waiting on them to see whether a second
    // tap is coming makes the reader feel sluggish. Only the overlay toggle
    // (and taps that hit no zone at all) are held back, so double tap to zoom
    // lives in the centre zone, which covers most of the screen and widens
    // further once zoomed in.
    if (action && action !== "toggle_overlay") {
      this.clearTap()
      this.pendingAction = null
      this.lastTapAt = 0
      this.debug("tap -> nav", {x, y, action})
      this.pushEvent(action, {})
      return
    }

    this.debug("tap", {x, y, action})
    this.clearTap()
    this.pendingAction = action || null
    this.tapTimer = setTimeout(() => {
      this.tapTimer = null
      if (this.pendingAction) this.pushEvent(this.pendingAction, {})
    }, TAP_MS)
  },

  clearTap() {
    if (this.tapTimer !== null) {
      clearTimeout(this.tapTimer)
      this.tapTimer = null
    }
  },

  wheel(e) {
    if (!e.ctrlKey && !e.metaKey) return
    e.preventDefault()
    this.setZoom(this.zoom * (e.deltaY < 0 ? 1.15 : 1 / 1.15), e.clientX, e.clientY)
  },

  spread() {
    const [a, b] = [...this.pointers.values()]
    return Math.hypot(a.x - b.x, a.y - b.y)
  },

  midpoint() {
    const [a, b] = [...this.pointers.values()]
    return {x: (a.x + b.x) / 2, y: (a.y + b.y) / 2}
  },

  // --- zoom ----------------------------------------------------------------

  zoomBy(factor) {
    const r = this.el.getBoundingClientRect()
    this.setZoom(this.zoom * factor, r.left + r.width / 2, r.top + r.height / 2)
  },

  // Zoom about a viewport point, keeping the content under it in place.
  // Transform is `scale(z) translate(p)` about the element centre, so a
  // content point c sits at screen offset s = z * (c + p); holding c fixed
  // across a zoom change gives p' = p + s * (1/z' - 1/z).
  setZoom(next, clientX, clientY) {
    // Actual size can sit past MAX_ZOOM for a large scan on a small screen.
    const z = Math.max(MIN_ZOOM, Math.min(Math.max(MAX_ZOOM, this.actualSizeZoom() || 0), next))
    if (z !== this.zoom) {
      const r = this.el.getBoundingClientRect()
      const sx = (clientX === undefined ? r.left + r.width / 2 : clientX) - (r.left + r.width / 2)
      const sy = (clientY === undefined ? r.top + r.height / 2 : clientY) - (r.top + r.height / 2)
      const f = 1 / z - 1 / this.zoom
      this.panX += sx * f
      this.panY += sy * f
      this.zoom = z
    }
    if (this.zoom <= MIN_ZOOM + 0.001) {
      this.zoom = MIN_ZOOM
      this.panX = 0
      this.panY = 0
    }
    this.render()
  },

  // Double tap: in to "page width fills the screen", or back out if zoomed.
  toggleZoom(clientX, clientY) {
    if (this.zoom > ZOOMED) {
      this.setZoom(1)
      return
    }
    const fit = this.fitWidthZoom()
    if (fit && fit > 1.05) {
      // The pages are centred, so zoom about the centre line: the left and
      // right edges land exactly on the screen edges. Vertically, keep the
      // tapped spot in place.
      const r = this.el.getBoundingClientRect()
      this.setZoom(fit, r.left + r.width / 2, clientY)
    } else {
      // Already as wide as the screen (portrait phone, "fit width" mode).
      this.setZoom(FALLBACK_ZOOM, clientX, clientY)
    }
  },

  // Triple tap: one image pixel per CSS pixel -- 100% on the zoom readout.
  zoomToActualSize(clientX, clientY) {
    const actual = this.actualSizeZoom()
    if (actual) this.setZoom(actual, clientX, clientY)
  },

  pageImages() {
    const pages = this.pagesEl()
    return pages ? [...pages.querySelectorAll("img")] : []
  },

  // Zoom factor at which the visible page(s) span the reading area's width.
  fitWidthZoom() {
    const shown = this.pageImages()
      .reduce((sum, img) => sum + img.getBoundingClientRect().width, 0) / this.zoom
    return shown ? this.el.getBoundingClientRect().width / shown : null
  },

  // Zoom factor that shows the page at its natural pixel size.
  actualSizeZoom() {
    const img = this.pageImages()[0]
    if (!img || !img.naturalWidth) return null
    const shown = img.getBoundingClientRect().width / this.zoom
    return shown ? img.naturalWidth / shown : null
  },

  // --- rendering -----------------------------------------------------------

  pagesEl() {
    return document.getElementById("reader-pages")
  },

  currentPageSrc() {
    const img = this.pagesEl() && this.pagesEl().querySelector("img")
    return img && img.src
  },

  render() {
    this.clampPan()
    const pages = this.pagesEl()
    if (pages) {
      pages.style.transform =
        `scale(${this.zoom}) translate(${this.panX}px, ${this.panY}px)`
    }

    const zoomed = this.zoom > ZOOMED
    // Shrink the nav zones when zoomed so most of the area is free to pan.
    const side = zoomed ? ZONE_SIDE_ZOOMED : ZONE_SIDE
    const left = this.el.querySelector(".reader-zone-left")
    const right = this.el.querySelector(".reader-zone-right")
    const center = this.el.querySelector(".reader-zone-center")
    if (left) left.style.width = `${side}%`
    if (right) right.style.width = `${side}%`
    if (center) {
      center.style.left = `${side}%`
      center.style.width = `${100 - 2 * side}%`
    }
    this.el.style.cursor = zoomed ? "grab" : ""

    // The readout is a cell of the zoom controls, so it slides away with the
    // overlay. It shows the page's real scale: 100% is actual size.
    const level = document.getElementById("reader-zoom-level")
    if (level) {
      const actual = this.actualSizeZoom()
      level.textContent = new Intl.NumberFormat(document.documentElement.lang || undefined, {style: "percent"})
        .format(Math.round((actual ? this.zoom / actual : this.zoom) * 100) / 100)
      level.style.display = zoomed ? "flex" : "none"
    }
  },

  clampPan() {
    if (this.zoom <= MIN_ZOOM) {
      this.panX = 0
      this.panY = 0
      return
    }
    const r = this.el.getBoundingClientRect()
    const maxX = r.width * (this.zoom - 1) / (2 * this.zoom)
    const maxY = r.height * (this.zoom - 1) / (2 * this.zoom)
    this.panX = Math.max(-maxX, Math.min(maxX, this.panX))
    this.panY = Math.max(-maxY, Math.min(maxY, this.panY))
  }
}

if ("serviceWorker" in navigator) {
  const noCache = document.querySelector('meta[name="sw-no-cache"]')?.content === "true"
  const swUrl = "/sw.js" + (noCache ? "?nocache=1" : "")
  window.addEventListener("load", async () => {
    const regs = await navigator.serviceWorker.getRegistrations()
    for (const reg of regs) {
      const url = reg.active?.scriptURL || reg.installing?.scriptURL || reg.waiting?.scriptURL || ""
      if (noCache !== url.includes("nocache=1")) await reg.unregister()
    }
    navigator.serviceWorker.register(swUrl)
  })
}

// Live navigation swaps the page over the WebSocket, so the target's images only
// start loading once the new page has rendered. Hovering (or touching/focusing)
// a link warms the HTTP cache with them instead. The URLs have to match what the
// target page renders exactly -- see BookLive's hero cover/backdrop and
// ReaderLive's page <img>.
const prefetchedImages = new Set()

function prefetchImagesFor(href) {
  let url
  try { url = new URL(href, window.location.href) } catch (_) { return [] }
  if (url.origin !== window.location.origin) return []

  let m
  if ((m = url.pathname.match(/^\/book\/(\d+)$/))) {
    return [`/api/books/${m[1]}/cover?s=l`, `/api/books/${m[1]}/cover?s=s`]
  }
  if ((m = url.pathname.match(/^\/read\/(\d+)$/))) {
    // Without page=0 the reader resumes at a page only the server knows.
    const format = url.searchParams.get("format")
    if (url.searchParams.get("page") === "0" && format) {
      return [`/api/books/${m[1]}/page/0?format=${encodeURIComponent(format)}`]
    }
  }
  return []
}

// Data saver: the browser's Save-Data hint, or the account setting the app
// layout publishes (Settings > UI).
const savingData = () =>
  navigator.connection?.saveData || document.querySelector("[data-data-saver='on']") !== null

function prefetchLink(link) {
  if (savingData()) return
  for (const src of prefetchImagesFor(link.href)) {
    if (prefetchedImages.has(src)) continue
    prefetchedImages.add(src)
    new Image().src = src
  }
}

function initImagePrefetch() {
  const linkOf = (e) => e.target.closest?.("a[href]")
  let hoverTimer = null

  // Short delay so sweeping the pointer across a grid does not fetch every cover.
  document.addEventListener("mouseover", (e) => {
    const link = linkOf(e)
    if (!link) return
    clearTimeout(hoverTimer)
    hoverTimer = setTimeout(() => prefetchLink(link), 65)
  })
  document.addEventListener("mouseout", (e) => {
    if (linkOf(e)) clearTimeout(hoverTimer)
  })

  const now = (e) => {
    const link = linkOf(e)
    if (link) prefetchLink(link)
  }
  document.addEventListener("touchstart", now, {passive: true})
  document.addEventListener("focusin", now)
}

// A second copy of this bundle on the page would stand up a second LiveSocket,
// which fails with "Cannot bind multiple views to the same DOM element" and
// leaves every hook mounted twice -- two ReaderZoom instances fighting over the
// same transform. Refuse to boot twice, and say so loudly: the duplicate
// <script> tag is the thing that needs fixing.
if (window.__stashixBooted) {
  console.error(
    "app.js was evaluated twice -- skipping the second LiveSocket. " +
    "Check the page source for a duplicate <script src=\"/assets/app.js\"> " +
    "(usually a LiveView template rendering its own <html>/<head> inside the root layout)."
  )
} else {
  window.__stashixBooted = true

  let csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
  let liveSocket = new LiveSocket("/live", Socket, {
    longPollFallbackMs: 10000,
    // tz_offset: minutes east of UTC, for dates picked in the browser (share links).
    params: {_csrf_token: csrfToken, tz_offset: -new Date().getTimezoneOffset()},
    hooks: Hooks
  })

  // Show progress bar on live navigation and form submits
  topbar.config({barColors: {0: "#29d"}, shadowColor: "rgba(0, 0, 0, .3)"})
  window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
  window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

  // A live navigation swaps the whole page but leaves focus on <body>, so a
  // screen reader says nothing. Move focus to the new page's h1 (or <main>)
  // so it is announced. Only on navigate ("redirect"): patches, the first load
  // and reconnects ("initial") keep focus where it is, and so does a page
  // that already focused something itself (autofocus, a hook).
  window.addEventListener("phx:page-loading-stop", ({detail}) => {
    if (detail?.kind !== "redirect") return
    requestAnimationFrame(() => {
      const active = document.activeElement
      if (active && active !== document.body && active.isConnected) return
      const main = document.getElementById("main")
      if (!main) return
      const target = main.querySelector("h1") || main
      if (!target.hasAttribute("tabindex")) target.setAttribute("tabindex", "-1")
      target.focus({ preventScroll: true })
      // A hidden h1 cannot take focus; fall back to <main>.
      if (document.activeElement !== target) main.focus({ preventScroll: true })
    })
  })

  // Theme: the server pushes the account's choice on connect and on change.
  // The cookie lets the root layout draw the next full page load in the same
  // theme before the socket is up (Layouts.theme_attr/1).
  window.addEventListener("phx:set-theme", ({detail: {theme}}) => {
    document.documentElement.dataset.theme = theme
    document.cookie = `stashix_theme=${theme}; path=/; max-age=31536000; samesite=lax`
  })

  // Closing a URL-driven dialog pops the history entry that opened it (see
  // StashixWeb.DialogHistory), so "back" does not reopen it.
  window.addEventListener("phx:history-back", () => window.history.back())

  // Clear a text input client-side and keep the cursor in it. Used alongside a
  // server push, since LiveView won't overwrite the value of a focused input.
  window.addEventListener("stashix:clear-input", (e) => {
    e.target.value = ""
    e.target.focus()
  })

  // Arrow buttons on a shelf: scroll the row by most of its visible width.
  window.addEventListener("stashix:scroll-by", (e) => {
    e.target.scrollBy({ left: e.detail.pages * e.target.clientWidth * 0.8, behavior: "smooth" })
  })

  // Client-side modals (the cover lightbox): a native <dialog> opened and
  // closed without a server round trip.
  window.addEventListener("stashix:show-modal", (e) => e.target.showModal())
  window.addEventListener("stashix:close-modal", (e) => e.target.closest("dialog")?.close())

  // Success flashes clear themselves after 6 s; clicking does the same thing
  // sooner. The countdown pauses while the pointer or focus is on the flash,
  // so it can be read (WCAG 2.2.1). Error flashes never clear themselves.
  window.addEventListener("stashix:flash-shown", (e) => {
    const el = e.target
    if (el.id === "flash-error" || el.classList.contains("flash-caption-error")) return
    let remaining = 6000
    let startedAt = 0
    let timer = null
    let hovered = false
    let focused = false
    const dismiss = () => el.isConnected && el.offsetParent !== null && el.click()
    const start = () => {
      if (timer || hovered || focused) return
      startedAt = Date.now()
      timer = setTimeout(dismiss, remaining)
    }
    const pause = () => {
      if (!timer) return
      clearTimeout(timer)
      timer = null
      remaining = Math.max(1000, remaining - (Date.now() - startedAt))
    }
    el.addEventListener("mouseenter", () => { hovered = true; pause() })
    el.addEventListener("mouseleave", () => { hovered = false; start() })
    el.addEventListener("focusin", () => { focused = true; pause() })
    el.addEventListener("focusout", (ev) => {
      if (el.contains(ev.relatedTarget)) return
      focused = false
      start()
    })
    start()
  })

  window.addEventListener("stashix:scroll-to", (e) => {
    const el = document.getElementById(e.detail.id)
    if (el) el.scrollIntoView({ behavior: "smooth", block: "start" })
  })

  // The browser's Save-Data hint turns data saver on for CSS too (series card fans).
  if (navigator.connection?.saveData) document.documentElement.dataset.dataSaver = "on"

  initImagePrefetch()

  // Offline banner: show when the WebSocket drops, hide on reconnect.
  const wsBanner = document.getElementById("ws-offline-banner")
  const wsReconnectBtn = document.getElementById("ws-reconnect-btn")
  if (wsBanner) {
    let offlineTimer = null
    let everConnected = false

    liveSocket.socket.onOpen(() => {
      everConnected = true
      clearTimeout(offlineTimer)
      wsBanner.hidden = true
    })

    liveSocket.socket.onClose(() => {
      // Intentional disconnects (phx-trigger-action submit, page unload) aren't outages.
      if (!everConnected || liveSocket.isUnloaded()) return
      clearTimeout(offlineTimer)
      // Short delay avoids flashing the banner during normal reconnects.
      offlineTimer = setTimeout(() => { wsBanner.hidden = false }, 1500)
    })

    wsReconnectBtn?.addEventListener("click", () => window.location.reload())
  }

  // connect if there are any LiveViews on the page
  liveSocket.connect()

  // Phoenix never leaves the LongPoll fallback on its own: reconnects stay on
  // LongPoll, and sessionStorage makes every later load in the tab skip the
  // WebSocket too. One slow WS attempt (server restart, proxy hiccup) would
  // pin the tab to polling for good. While on LongPoll, probe the WebSocket
  // endpoint now and then; once it answers, forget the fallback and swap back.
  const socket = liveSocket.getSocket()
  const LongPoll = socket.getLongPollTransport()
  setInterval(() => {
    if (socket.transport !== LongPoll || document.hidden || liveSocket.isUnloaded()) return
    // Swapping drops in-flight pushes, so leave a running upload alone.
    if (document.querySelector("input[data-phx-active-refs]:not([data-phx-active-refs=''])")) return

    const probe = new WebSocket(socket.endPointURL())
    const giveUp = setTimeout(() => probe.close(), 5000)
    probe.onopen = () => {
      clearTimeout(giveUp)
      probe.close()
      if (socket.transport !== LongPoll) return
      sessionStorage.removeItem("phx:fallback:LongPoll")
      // connect() runs the normal WS-first attempt again, LongPoll still the fallback.
      socket.replaceTransport(WebSocket)
      socket.connect()
    }
    probe.onerror = () => clearTimeout(giveUp)
  }, 30000)

  // CSS is render-blocking so by the time this deferred script runs the page is
  // fully styled. Fade out the initial-load cover; fast loads never saw the
  // spinner (500 ms animation-delay), slow loads see it disappear cleanly.
  // On a cold load this can run before the cover's style is computed; then no
  // transition runs and transitionend never fires. Stop it catching clicks
  // straight away and remove it on a timer as well (0.25 s fade + margin).
  const stxLoader = document.getElementById("stx-loader")
  if (stxLoader) {
    stxLoader.style.pointerEvents = "none"
    stxLoader.style.opacity = "0"
    stxLoader.addEventListener("transitionend", () => stxLoader.remove(), { once: true })
    setTimeout(() => stxLoader.remove(), 400)
  }

  // expose liveSocket on window for web console debug logs and latency simulation:
  // >> liveSocket.enableDebug()
  // >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
  // >> liveSocket.disableLatencySim()
  window.liveSocket = liveSocket
}
