# Stability and performance work — 2026-10-01

Goal: preserve capture, panel, annotation and shortcut behavior while fixing the audited resource, ownership and asynchronous ordering bugs. macOS 15+, AppKit, Korean localization keys and vendored KeyboardShortcuts remain the baseline.

Implementation and verification:

- [x] Package SwiftPM resource bundles; verify a Recorder can load with its build-time resource path absent in a temporary fixture.
- [x] Render the composite once into a Retina-aware bitmap; verify release, colors, annotation placement and resize reuse. Invalidate the drag-file cache when the image changes; verify changed pixels while retaining files for asynchronous drop receivers. Use UTF-16 text ranges.
- [x] Encode history to hidden temporary files off-main, commit only valid generations atomically, report completion, and retain undo-close images until the backing file exists. Verify clear-during-save, failures, immediate reopen and eventual bitmap release.
- [x] Serialize clipboard ownership by request and pasteboard change count. Move OCR and save encoding off-main with main-actor UI feedback. Verify copy ordering, external clipboard changes and export errors.
- [x] Lock capture state before suspension and reuse permission/shareable-content queries. Convert fixed pixel input to display points and validate finite bounds. Verify session exclusion and geometry at 1x/2x.
- [x] Keep hidden panel state consistent on new presentation; resolve main panels and detached chrome together in actual window order and synchronize levels. Verify hide/show/new-image and real AppKit overlapping window cases.
- [x] Run standalone regression checks, release build, bundle/signature checks and independent code review; record manual coverage gaps.

The regression runner compiles real application sources with fixtures appended to the same source file when private state needs inspection. It does not require XCTest, screen recording access, the general clipboard, or the user's history directory.

Ruling: work on a local branch in the shared checkout; no extra worktree or automatic install. Defer broad class splitting and asynchronous history-menu refresh until measured: both expand behavior changes without fixing the confirmed defects.

Validation:

- `make verify`: 45/45 standalone checks, release build, strict code-signature verification and real Recorder resource loading with its developer build fallback removed all passed.
- `git diff --check`, shell syntax and plist/localization syntax checks passed.
- Independent review found out-of-order saves and Display P3 clipping. Both received failing regressions, fixes and passing whole-suite runs.
- Additional checks cover move cache exclusion, successful undo-close fallback release, already-pruned files retaining no bitmap, and the minimum Retina pixel crop.
- A failing real AppKit regression reproduced rear detached chrome suppressing foreground hover. All ten hover checks now pass, including front/rear toolbar and badge cases, hidden chrome, click-through and panel reordering. `NSApplication.orderedWindows` excludes panels ([Apple documentation](https://developer.apple.com/documentation/appkit/nsapplication/orderedwindows)); use `NSWindow.windowNumbers(options: [])` for active-space front-to-back order instead.
- Focused independent review of the final hover fix found no critical or important defects. The pointer-gap transition and delayed hide animation have not been exercised visually; window-order tests cover the occlusion decision.

Ruling: keep drag files readable after panel changes/close, matching the original lifetime. Immediate cleanup could break asynchronous receivers. Broad class splitting and asynchronous history-menu refresh remain deferred.

Manual coverage gaps: actual region/window capture and permission prompts, mixed-scale displays and Spaces, and Finder/Mail/Preview file drops. Desktop inspection confirmed an installed HoldImg process is already running with no open panels; the revised build was not substituted for that running application. These are untested scenarios, not confirmed remaining defects. The previously deferred detached-chrome occlusion defect is now fixed and covered by real AppKit window tests.

Follow-up audit — 2026-11-29:

- `make check` had stopped compiling under Swift 6.4: the swift-build backend emits `KeyboardShortcuts.swiftmodule`/`.o` flat in the products directory and the resource accessor under `Intermediates.noindex`. Both scripts now accept either layout. The new accessor has no hard-coded build path and checks `Bundle.main.resourceURL` first; the vendored lookup stays for older toolchains.
- Capture stitching, rotate, flip and bake still drew into device RGB, so the composite's P3 fix never applied to real captures. `CGContext.rgba(width:height:matching:)` (Geometry.swift) is now the one way to make a redraw canvas.
- An independent review of FloatingImageView/CaptureOverlayWindow reported 12 findings; each was confirmed by reading the code before it was fixed. Annotation undo is now a snapshot stack (`undoHistory`).
- `make verify`: 54/54 checks. Every new check was confirmed to fail when its fix is reverted. The overlay residue fixes, the text-offset fix and the zoom-commit fix are visual and were not exercised manually.

Performance pass — 2026-12-02 (measured at 3024×1964 against the real 30-file history folder):

- First menu open decoded every thumbnail on main: 0.5–0.6s total, up to 76ms per file. Decoding is now off-main and sequential, with placeholders in the rows.
- The first right-drag of each panel encoded a PNG on main (~100–110ms). Committed history files and opened files are now handed over directly.
- Measured and left alone: text-drag composite rebuild 2.4ms/event, overlay backdrop 17ms/display, rotate 17ms, PixelSampler 1ms, reopen 64ms (once). Auto-copy encodes PNG separately from the history save (~100ms extra, off-main). Sharing that encode would couple the two paths, so it was skipped.
- `make verify`: 61/61. Each new check was confirmed to fail without its change. It has not been checked visually that an open menu redraws rows as thumbnails arrive. AppKit applies NSMenuItem.image changes to open menus, and main-queue work runs during menu tracking.

Known build warning: the vendored KeyboardShortcuts retroactive `ModifierFlags` conformance warning is unchanged. The failure-path test intentionally logs one staging error in a temporary non-directory fixture.
