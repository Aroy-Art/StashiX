/*
 * SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

// The part of the window the user can actually see, in the coordinates that
// position: fixed uses. Mobile browsers leave the layout viewport alone when
// the on-screen keyboard opens and only shrink the visual viewport, so
// anything placed against window.innerHeight ends up under the keyboard.
export function visibleArea() {
  const vv = window.visualViewport
  if (!vv) return {top: 0, bottom: window.innerHeight}
  return {top: vv.offsetTop, bottom: vv.offsetTop + vv.height}
}

// Touch screens get a keyboard that covers half the page, so a menu should
// not raise one just by opening.
export const touchFirst = () => window.matchMedia("(pointer: coarse)").matches
