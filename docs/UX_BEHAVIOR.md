# UX Behavior

[Documentation](README.md) · [Product specification](../PRODUCT_SPEC.md) · [Contributor guide](../CONTRIBUTING.md)

This document defines interaction behavior and state transitions. Product scope belongs in `PRODUCT_SPEC.md`; platform structure belongs in `docs/ARCHITECTURE.md`.

## Interaction regions

- **Activation hot zone:** a deliberately narrow strip at the selected outer desktop edge.
- **Main Panel region:** the primary EasyFlow surface at the screen edge.
- **Secondary Panel region:** a contextual surface directly inward from Main.
- **Grace region:** the combined traversal area and short-lived state used to prevent dismissal while the pointer legitimately moves between panels.

Right (default) chooses the screen with greatest desktop-coordinate `frame.maxX`; Left chooses smallest `frame.minX`. EasyFlow does not install activation edges on other displays.

## Activation state machine

| State | Entry | Behavior | Exit |
| --- | --- | --- | --- |
| Hidden | App resident; no visible UI | Minimal idle activity; observe edge entry without a high-frequency render loop | Pointer enters hot zone → `PotentialActivation` |
| PotentialActivation | Pointer enters narrow hot zone | Start approximately 300 ms dwell; do not expose UI or take focus on a mere crossing | Dwell completes → `MainVisible`; pointer exits → `Hidden` |
| MainVisible | Intentional dwell completed | Reveal Main Panel and prepare Quick Note input | Pointer immediately abandons → `Hidden`; context hover → `SecondaryVisible`; editing/drag/settings → `Interacting` |
| SecondaryVisible | Quick Notes or Main Task context active | Keep Main open; show one contextual Secondary Panel | Context changes → update in place; explicit collapse strip above Recently Completed → collapse Secondary; leave all regions after grace → staged closing |
| Interacting | Keyboard, click, edit, drag, or Settings interaction begins | Do not dismiss while the user is interacting; cancel stale hover/close timers | Interaction ends → appropriate visible state; explicit/qualified exit → staged closing |
| StagedClosing | Pointer leaves after genuine Secondary interaction | Close Secondary first, then Main after a short grace interval under one second | Re-entry → cancel closing; timers complete → `Hidden` |

The 300 ms value is an edge-activation protection only. It is not a task-hover delay.

## Intentional focus and restoration

After intentional activation, keyboard input goes directly to the Quick Note capture field without an extra click. Focus must not move during `PotentialActivation`; a transient pointer crossing must never steal keystrokes from Safari, Xcode, Terminal, or another application.

The window coordinator records the previously active application before activation. If EasyFlow takes focus and the interaction is immediately abandoned, it restores the prior application where macOS permits. A real EasyFlow interaction follows normal activation behavior.

Previous-application restoration is scoped to one panel presentation on one Space. If the active Space changes while EasyFlow is presented, that session's saved application is invalidated; dismissal leaves the current Space and its current application untouched. A later presentation starts a fresh same-Space restoration session.

## Quick Note keyboard and data-safety semantics

- Intentional activation places keyboard focus in the Quick Note composer without a click.
- Post-v1 polish: `Return` explicitly commits the non-empty note to the inbox, resets the composer, and leaves it ready for another capture. `Command+Return` may remain an equivalent submit path.
- The Quick Note composer is quick-capture text, not paragraph composition; `Return` does not insert a newline into the saved note.
- While typing, the non-empty composer is persisted as one debounced draft rather than creating duplicate inbox notes.
- When EasyFlow closes or the composer loses focus, a draft containing non-whitespace text or images is committed automatically; a draft without either is discarded.
- Relaunch restores an interrupted persisted draft until it has been committed.

These semantics keep ordinary capture fast and protect typed drafts from accidental dismissal, focus changes, or process interruption.

## Main and Secondary Panels

- Main opens first from the selected edge.
- Secondary opens immediately inward from Main when Quick Notes or a Main Task becomes contextual.
- Only one Secondary Panel exists. Its content changes in place rather than closing and reopening or spawning overlapping windows.
- Main and Secondary overlay the current application and never resize or shift it.
- The panels must remain available over maximized/fullscreen applications and across Spaces.
- Edge activation in Brave, VS Code, or any other native fullscreen app must keep that fullscreen Space active. Main appears above the app first; Secondary follows inward. Dismissal returns to the same app and Space without an unnecessary EasyFlow activation.
- A macOS active-Space change cancels pending activation/dismissal timers, normalizes transitional panel state, and reasserts window frames and ordering from the logical Main/Secondary presentation state. Window `isVisible` alone is never treated as proof that a panel is visible on the active Space.
- Classic is the default and uses the original geometry exactly: each panel uses 20% of display width clamped to 360–520 points, with an 8-point outer margin/gap. The vertical inset is 8% of display height clamped to 64–96 points.
- Compact reduces width to 17% clamped to 300–440 points and reduces Classic height by 120 points. Spacious increases width to 24% clamped to 420–620 points and increases Classic height by 100 points. Custom uses stored Width and Height point values. Non-Classic sizes are centered vertically and clamped to the selected display so both panels remain inside it. Main and Secondary always share width, height, and alignment; content scrolls inside a fixed panel height.
- Main visually slides from and back into the selected edge. Secondary slides inward from Main and retracts toward it with calmer independent timing: about 0.28 seconds to open and 0.35 seconds to close. Context replacement within a visible Secondary updates in place without replaying the entrance transition. Reduce Motion uses immediate frame changes.

## Context switching

| Pointer transition | Required result |
| --- | --- |
| Hidden → edge dwell | Reveal Main after intentional dwell |
| Quick Notes area → Secondary | Show Quick Notes browser |
| Main Task A → Secondary | Show Task A details |
| Task A → Task B | Keep both panels open and replace A with B immediately |
| Quick Notes → Task | Reuse Secondary and replace browser with task details |
| Task → Quick Notes | Reuse Secondary and replace details with browser |
| Secondary → another Main Task | Keep Main open and switch context |
| Secondary → empty/non-contextual Main area | Keep Secondary open |
| Secondary → invisible collapse strip above Recently Completed | Collapse Secondary; keep Main open |
| Main ↔ Secondary traversal | Do not dismiss during legitimate traversal |

The AppKit Main-context router owns this distinction. Quick Notes and task row rectangles are contextual. Empty background, section/footer space, gaps, and other non-owned areas do not clear Secondary. One invisible horizontal strip immediately above Recently Completed emits the central `clearSecondary` event; `clearSecondary` transitions to engaged Main and issues only `hideSecondary`. Narrow gaps between adjacent task rows and movement through the inward Main boundary toward Secondary are traversal regions, so they never collapse the panel mid-crossing.

Quick Notes and every visible Main Task row are full contextual hover surfaces. The AppKit capture editor emits native hover entry. Secondary opens above Main at a nonzero visible start alpha, settles entirely inside the selected display directly inward from Main, and content replacement never replays entrance.

Main Task contextual hover is resolved from AppKit `mouseMoved` against the current rendered row frames; it does not depend on SwiftUI hover delivery. Repeated movement within one row is deduplicated, A→B emits one replacement, and leaving rows toward the bridge does not clear Secondary.

Task hover uses no debounce (`0 ms`) and replaces Secondary content immediately.

## Closing behavior

An immediately abandoned activation closes Main immediately or effectively immediately; do not impose a one-second dismissal delay.

After meaningful Secondary interaction, Secondary receives 250 ms of re-entry grace and closes first; Main closes 180 ms later. An engaged Main without Secondary uses 180 ms. Pointer re-entry cancels pending close tasks. The 8-point panel gap belongs to the combined interaction bridge so the user does not fight dismissal while traversing.

## Quick Notes interaction

- Intentional activation routes typing to the capture field.
- Capture uses an AppKit-backed `NSTextView`/`NSScrollView` with system body typography, a 10×9-point text-container inset, zero line-fragment padding, native selection/IME behavior, and no independent fake caret geometry.
- Committed notes appear immediately below the composer in a bounded compact inbox and remain available in the Secondary browser.
- The browser shows generated/explicit title, creation date/time, and identifying preview.
- Opening supports reading and editing without changing the underlying body merely to generate a label.
- Quick Note and Attached Note cards use one visible editable title. If no explicit title exists, that title is derived from the first three meaningful body words and updates as the body changes.
- Notes can be deleted and reordered locally.
- A drag from the inbox to a Main Task moves the existing note into Attached Notes only after a successful drop.
- A failed or cancelled drop leaves the note unchanged in the inbox.
- A successful drop preserves stable identity, body, timestamps/history where sensible, and assigns ownership to the target task.

## Main Task creation and editing

- `+ New Task` starts a compact inline title flow.
- Do not introduce a modal creation form.
- The inline composer starts with Effort `1` visibly selected. Opening it focuses the title field immediately; one Return with a non-empty title creates the Main Task using the selected effort. Empty or whitespace-only titles do nothing.
- A user may select Effort `2`, `3`, or `4` before creation by clicking its option or focusing the effort strip and using Left/Right arrows or number keys `1...4`. Return from the focused strip or Add confirms the selected effort. These keys are scoped to the strip and never apply to a text editor. Escape cancels creation. The selected value and keyboard focus are visibly distinct.
- Opening an existing Main Task's effort editor begins at its saved effort. Arrow keys move a draft selection, Return commits it, Escape discards it, and clicking another value commits immediately. Losing focus without a selection does not change the saved effort.
- Hover reveals Description, Steps, then Attached Notes in Secondary.
- Title, Description, effort, style, Step content, and Attached Note title/body content remain editable through low-friction native controls.

## Reordering quality bar

Main Tasks, Steps, and retained Quick Note ordering use stable row identity and local sort order. Dragging must provide:

- immediate or near-immediate pickup;
- a clear destination indicator;
- smooth movement without accidental text selection;
- no janky full-list rerendering;
- a single persistence commit on release where practical;
- cancellation that leaves the original order intact.

Use a direct drag gesture when it materially improves responsiveness over macOS system drag behavior.

Internal reorder uses direct local gestures and a thin insertion bar at an exact collection boundary. It never highlights a row as a container or uses copy-style `NSItemProvider` semantics. Only Quick Note attachment uses a cross-window payload and target-row highlight.

Compact Quick Note rows have no grip or arrow-only target. AppKit captures the row drag: movement within the inbox resolves an insertion boundary, while movement over a Main Task switches to attachment targeting. Steps likewise remove the grip; AppKit captures row background outside the registered checkbox/title/notes editing rectangles.

For Main Tasks, the title/body region—not a tiny grip—is the direct reorder surface. A 4-point movement threshold separates click from drag. Checkbox and effort controls remain outside that gesture; right-click context menus, hover, scrolling, and note attachment remain available.

The Main `NSHostingView` captures the left-button sequence only when mouse-down hits the registered title/body rectangle. It suppresses ScrollView drag arbitration for that sequence, derives insertion from actual row midpoints, commits once on mouse-up, and cancels without writes on Escape. Normal wheel/trackpad scrolling remains SwiftUI-owned outside a reorder sequence.

## Settings dismissal

Settings provides a visible `Done` control, Escape dismissal, and Command+W dismissal. While presented, Settings holds the EasyFlow interaction open; closing returns to Main and re-evaluates the pointer state rather than trapping or orphaning focus.

Settings exposes the current SMAppService Launch at Login state, appearance selection, and Reminders recovery. Registration failures use user-facing copy and refresh from the system status rather than pretending the toggle succeeded.

Panel Size uses four selectable cards: Compact, Classic, Spacious, and Custom. Classic starts selected for existing and new installations. Width and Height sliders display the actual paired panel dimensions in points and apply changes live through `PanelLayout`; moving either slider selects Custom. Selecting Custom restores its last stored values, while selecting Classic restores the original responsive geometry. The sliders remain keyboard accessible, show visible tick markers, and are clamped by the selected display. A Translucent background toggle changes both workspace panels and reminder-banner surfaces; Standard uses a regular material, Frosted uses an ultrathin material, and supported Liquid Glass uses glass when enabled. Off and Reduce Transparency use an opaque native surface. The chosen toggle value persists across relaunches.

Both dimension controls use the same AppKit `NSSlider` with native tick marks disabled and one evenly spaced ruler drawn from the actual AppKit bar rectangle. Its pointer action quantizes to 10-point steps; keyboard arrows and VoiceOver increment/decrement use the same step. The label remains on the left, the current point value on the right, and the track fills the intervening width.

Settings offers Quit EasyFlow through normal app termination, which flushes pending editors and capture before exit. `Uninstall EasyFlow…` explains that removal is manual: after confirmation it deregisters Launch at Login, reveals the running `.app` in Finder, and requests normal termination. The app remains installed until the user moves it to Trash. The database, attachments, preferences, and Apple Reminders remain untouched.

Software Updates in Settings shows the installed version/build, an Automatically check for updates toggle, Check for Updates, status, release notes, and Install Update or View Release. Checking, up-to-date, available, and failure states are explicit. Automatic checks are quiet and never open the workspace or interrupt editors. Later suppresses the same version's indicator; a new version can appear again. Install Update is available only in public builds with all three signed assets. Public builds omit the Preview Update UI menu, development explanations, and the entire Fullscreen Diagnostics section from the Settings view hierarchy. A development build explains that it cannot auto-install and retains those testing controls. User-writable installations update after an explicit click and save-aware quit; protected or translocated locations reveal the verified app for manual replacement. No unsigned historical artifact is silently trusted. See [UPDATES.md](UPDATES.md).

Post-v1 polish adds a Compact/Comfortable Main Task row density setting. The setting affects Main Task row spacing and row thickness in the Main Panel only.

## Completion and deletion interaction

- Completing a Step checks and dims it without moving or hiding it.
- Completing a Main Task removes it from active tasks and adds it to Recently Completed while synchronizing completion.
- Recently Completed presents the five newest completed Main Tasks without destroying older local history. It has no restore or uncomplete action in v1.
- Deleting a Main Task must make the external deletion consequence clear enough to avoid surprise, then delete the Reminder and soft-delete local context.
- EasyFlow keeps the five newest deleted Main Tasks. A sixth deletion purges the oldest task and its owned local data without exposing a Trash UI.
- Quick Note deletion should protect against accidental loss without turning trash into a heavy workflow.

## Reminders exceptional state

Normal synchronization is quiet. Settings shows only Connected, Needs Access, Synchronizing, Access Denied, ambiguity, or error/retry state. Tasks imported from Reminders show a compact `?` with “Effort not set”; Task Detail offers `1...4`, and assignment remains local.

For unrated imports, Task Detail displays `Set effort` and four immediate buttons. Assignment updates Main presentation and persistence only; it never marks synchronized title/completion pending.

`Recently Completed` renders at most five tasks, ordered by completion time descending with stable UUID tie ordering. This presentation limit does not purge history.

## Internal reminder banner

EasyFlow reminder banners are internal transient overlays, not macOS notifications. When enabled, the app schedules one reminder timer at a time from the current workspace snapshot. The chosen task is the first active Main Task in EasyFlow order whose reminder exclusion flag is false; if all active tasks are excluded, no banner appears.

The banner's AppKit hosting view uses the same continuous 22-point layer mask as Main and Secondary so material and hosted content cannot draw square extensions beyond the lower rounded corners.

The banner appears near the top of the selected panel side, remains compact, truncates long task titles to one line, does not steal keyboard focus while appearing, and auto-dismisses after about 6 seconds. Clicking it activates EasyFlow, opens Main and the task Secondary context, and ignores the click if the referenced task is no longer active.

Settings exposes global enable/disable, preset intervals, custom interval, and temporary pause. Pause survives relaunch through a paused-until timestamp and resumes automatically after that timestamp.

Disabling reminder banners smoothly collapses every reminder option below the global toggle. Selecting `Custom…` frequency reveals a compact `− / minutes / +` row. Pause offers 1 hour, 3 hours, Until Tomorrow, and `Custom…`; only the latter reveals its compact minute control and Pause action. Both custom values use 5-minute adjustments bounded to 5 minutes through 12 hours. The Settings panel resizes around the rows that are actually visible.

Task Description uses a native measured text view: 42 points when empty/short, content-driven growth and shrinkage, and a 156-point cap with internal scrolling beyond it.

## Appearance and accessibility

Use native typography, SF Symbols, adaptive contrast, macOS materials, restrained animation, context menus, continuous corners, and light/dark mode. Standard and Frosted appearances support the macOS 14 baseline; Liquid Glass is optional on macOS 26+. Controls include VoiceOver labels, keyboard behavior where practical, reduced-motion handling, focus indicators, and increased-contrast borders.

## Manual smoke scenarios

Use these repeatable manual checks for window-server behavior:

1. edge crossing shorter than the dwell does nothing and does not steal focus;
2. an intentional dwell reveals Main and accepts typing;
3. immediate abandonment restores the previous context and closes promptly;
4. Task A → Task B and Quick Notes ↔ Task switches Secondary in place;
5. traversal between panels never crosses an unintended dismissal gap;
6. overlays work over normal, maximized, fullscreen, and multiple Spaces;
7. the correct outermost display is selected for both panel sides and varied arrangements;
8. drag pickup, cancellation, drop indicators, and persistence remain fluid;
9. light/dark mode, reduced motion, and accessibility behavior remain usable.

For the panel reliability patch, repeat a 300 ms edge activation at least 20 times on one desktop. During several openings, immediately hover a task or Quick Notes before Main finishes sliding; Main must remain at the outer edge and Secondary must remain inward. Move rapidly Main → Secondary → Main, replace Task A with Task B, leave both panels, re-enter during each dismissal grace, and repeat open/close/open. At every point where Secondary is visible, Main must also be visible at its edge anchor. Repeat with Left side, a second display in a nonzero/negative coordinate arrangement, a fullscreen app, and a Space switch both while panels are steady and while each panel is animating. Check a real Quick Note draft, attached image, and Main Task still exist after quit/relaunch; verify no unexpected Apple Reminders change. Test light/dark and Reduce Motion separately because AppKit transition behavior differs.

For the fullscreen regression, put Brave in native fullscreen and repeat edge activation both before and after opening another independent Brave fullscreen Space; repeat with VS Code fullscreen, Left and Right sides, and a normal Desktop Space. After activation, confirm the panels are visibly above the current fullscreen app. Close them and confirm the same fullscreen app and Space remain active. When a failure occurs in a development build, enable `Record fullscreen panel diagnostics` in Settings and inspect `log stream --style compact --level debug --predicate 'subsystem == "io.github.natizh.easyflow" && category == "fullscreen"'`. The log includes an event epoch, not a private macOS Space ID; compare edge events, dwell/show commands, `isOnActiveSpace`, frame/level/behavior, and on-screen rank. No Accessibility permission or continuous polling is required.

For panel customization, open Main and Secondary, then change each size preset and drag both sliders while Settings is open. Both panels should resize together, remain in their edge/inward positions, and leave Settings on top. Return to Classic and compare its width and vertical margins with the original layout. Return to Custom after another preset and verify both previous Custom values return. Repeat on Left and Right, a narrower display, and a fullscreen Space; quit/relaunch to confirm persistence. Toggle Translucent background in Standard, Frosted, and available Liquid Glass, then enable macOS Reduce Transparency to confirm the solid fallback. Longer task/note lists should scroll inside the selected fixed panel height.

## Image notes, rich text, reminders, and Settings

Command-X/C/V/A, native selection, word selection, and contextual editing are available throughout editable workspace text. Multiline editors also support Command-B, Command-I, Command-U, and Control-Command-H for bold, italic, underline, and text-marker highlight. With no selection, formatting affects subsequently typed text. Highlight follows selected glyph ranges line-by-line with subtle rounded marker geometry rather than a paragraph-sized block. Paste into Quick Note capture or a persisted Quick/Attached Note body uses native image representations when present; ordinary text paste stays native. Multiple images appear once as ordered, rounded aspect-fit thumbnails below text. Image-only captures use the same Return/focus-loss/relaunch behavior. Failed imports retain the capture for retry; capture cannot be silently discarded during orderly quit.

A thumbnail opens a centered, screen-bounded native image preview. Escape, Command-W, and its close button close it. Settings opens in its own centered native panel and shows the running version/build. Both temporarily hold the coordinated surface open. Panel Side applies immediately, preserving context and draft while mirroring activation, Main/Secondary placement, animation, bridge regions, and traversal direction.

Step titles and text-only notes wrap and grow vertically. Checkbox alignment remains at the top; completion does not move the row. A centered rounded New Step entry retains Return-to-create. Text fields retain their editing menus; Step styling/deletion lives in the row action menu.

Regression smoke checks include full New Task/Settings click cycles, reminder banner placement/click navigation, reminder settings restore, text and screenshot paste, image-only/multiple-image captures, moving a note with images, direct Attached Note paste, rounded highlight rendering, Step chevron menus, lower panel corner clipping, rapid panel open/close, preview close paths, long Step content, measured-row reorder, both physical outer edges, fullscreen/Spaces, and two Launch Services quit/relaunch cycles. Record GUI checks actually exercised separately from synthetic geometry coverage; unavailable exotic arrangements alone do not block a release without a concrete failure.

## Keyboard and accessibility lifecycle

Reopening the installed app (Finder, Spotlight, or `open -a EasyFlow`) opens the workspace on the current Space and focuses Quick Note capture. The application menu also provides Open Workspace (Command-O). Quick Notes and Main Task titles are native buttons that explicitly open Secondary; task, Step, and note action menus provide keyboard-accessible reorder and note-attachment actions alongside pointer drag.

Tab/Shift-Tab leave multiline editors through AppKit's native key view loop; Return retains capture-submit behavior and inserts newlines in persisted editors. Standard text navigation and selection remain NSTextView-owned. Keyboard interaction or explicit detail opening cancels pointer dismissal and prevents hover from replacing the current task while navigating. Escape/Command-W in Secondary return to the originating Main responder; in Main they dismiss the workspace. Switching applications or Spaces ends keyboard ownership. Changing Panel Side in Settings preserves keyboard ownership across geometry reconfiguration. Ordinary pointer-only activation retains its immediate accidental-dismissal and traversal behavior.

Retreating panels clear their first responder and hide their accessibility subtree before animation, then order out. Secondary dismissal transfers key status to a visible Main on the active Space. Auxiliary close returns focus only after close completes, while EasyFlow owns activation, and only to a visible current-Space panel. Previous-app restoration additionally requires EasyFlow still to be the frontmost application; it must not override a newer application choice.

Space reconciliation retains native selection on still-current visible panels, clears responders on inactive panels, recalculates key loops, and posts a layout-change accessibility notification only for visible current-Space panels. It does not activate the app or force VoiceOver focus on a Space change. The invisible edge is excluded from accessibility.

Symbol-only task/Step/note/image controls expose contextual names. Circular action menus hide the extra native menu indicator, so only the circular icon is drawn without an overlapping chevron. Step completion exposes its current state. Decorative marks, drag handles with equivalent menu actions, and insertion bars are hidden from accessibility. Reminder frequency and pause adjustments have distinct names and minute values. Removing custom pause or paused-status controls returns keyboard focus to the surviving pause control; disabling reminders returns it to the enable toggle. Settings resizing retains the hosting view and does not rebuild responders.

The reminder banner remains non-key/non-main and never posts a focus notification merely on appearance. Its native window and button name the task. Retirement hides its subtree immediately; stale animation completions cannot hide a newer banner. Activation of a still-active task opens and keys Secondary; an obsolete task reference does nothing.

The accessibility verification record and release approval are documented in [ACCESSIBILITY_AUDIT.md](ACCESSIBILITY_AUDIT.md).

### Interrupted workspace actions

A failed submitted edit stays in memory for Retry or explicit Discard in Main. Orderly termination waits for local writes and stays open while a failure is unresolved. A newer edit to the same field supersedes its failed predecessor. New Step submissions retain separate retry payloads even when the editor has moved on. A completed New Task submission can only close its own composer session. Moving focus through an untouched title leaves the stored value unchanged.

Clicking a reminder during Settings or image preview defers navigation until the last auxiliary window closes. Only the latest requested task can open, once, provided it is still active. Dismissing the workspace cancels the request.
