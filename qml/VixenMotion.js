.pragma library
// SPDX-License-Identifier: MIT

/*
 * Global internal-navigation motion rules for Vixen apps (Vixen).
 * Every app context-menu page transition uses these exact values:
 *  - forward (tap into a new context menu): new page card slides in from the
 *    right over contextForwardDuration; previous page fades out over
 *    contextPreviousFadeDuration to contextPreviousFadeOpacity.
 *  - back gesture inside a context menu (not the main app menu screen): the
 *    shell applies a slight fade-out proportional to drag distance, reaching
 *    contextBackFadeMinOpacity at contextBackFadeMaxDistance, and restores to
 *    opacity 1 over contextBackFadeDuration.
 * All transitions use Easing.OutCubic.
 */
var contextForwardDuration = 240
var contextPreviousFadeDuration = 200
var contextPreviousFadeOpacity = 0.0
var contextBackFadeDuration = 140
var contextBackFadeMinOpacity = 0.72
var contextBackFadeMaxDistance = 240

/*
 * Global overlay/popup motion rule.
 * Every system overlay, app popup/dialog and OSD uses the same scale+fade
 * transition (VixenOverlay / VixenPopupCard): centre-origin popup scale
 * overlayOpenScale -> 1 with fade-in on open, 1 -> overlayCloseScale with
 * fade-out on close. Dim backdrops only fade so they never expose app edges.
 */
var overlayOpenDuration = 170
var overlayCloseDuration = 130
var overlayOpenScale = 0.92
var overlayCloseScale = 0.94
