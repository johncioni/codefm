# Operate the Code FM panel with VoiceOver and a keyboard

FM-54 design, revised after coordinator review on 2026-11-29. Make every panel action accessible while preserving the glass layout, playback rules, and dependency-free AppKit implementation. The deployment target remains macOS 13; runtime coverage is macOS 15 only. No macOS 13 machine is available.

Do not implement yet. Start from main after FM-57 and the settings lane, including FM-59, merge. FM-59 also edits HotkeyRecorderView; its recording behavior must survive this work.

## Choose native controls

Use `NSButton` for playback and action rows, `NSSwitch` for preferences, a pull-down `NSPopUpButton` for stations, and the existing `NSSlider` for volume. Keep decorative glass containers. Native controls supply accessibility semantics and Space activation; the panel supplies the extra keys specified below.

Keeping custom interactive views would require roles, values, press actions, focus handling, and keyboard activation on every component. Prefer native controls to reduce maintenance. Accept native switch appearance over the custom pill. Remove `GlassRow.hitTest` interception around child controls; keep focus rings visible and unclipped.

## Move files before changing behavior

The first implementation commit is a pure move, preserving layout, actions, and FM-57 behavior. Move these types into matching files under `Sources/`:

- `NowPlayingCardView.swift` and `CircularPlayButton.swift`
- `GlassVolumeRow.swift` and `LiquidGlassSliderCell.swift`
- `GroupContainer.swift` and `GlassRow.swift`
- `ToggleRow.swift` and `TogglePill.swift`
- `MenuRow.swift`, with its `MenuRowTrail` enum
- `Palette.swift`

Keep assembly, synchronization, station menu construction, and dismissal in `LiquidGlassMenuPanel.swift`; keep `MenuPanelPolicy` separate. Widen access only for cross-file references, including `Palette` and `MenuRowTrail`. Retain the shared `FlippedView`. Run all four gates and compare the panel before replacing controls in later commits; remove obsolete types with their replacements.

## Follow the system focus setting

Configure a cyclic `nextKeyView` chain: playback, station chooser, volume, Play at Start, Start at Login, Enable Global Hotkey, Configure Hotkey, About, What’s New, Quit. AppKit skips disabled or ineligible controls. Tab and Shift-Tab follow system Keyboard Navigation: with it off, only controls AppKit normally permits participate. VoiceOver still reaches every control. Do not override `canBecomeKeyView` or change the system preference.

Focus-order tests assert configured `nextKeyView` links and wraparound, never `nextValidKeyView`, which depends on the machine’s setting. For each keyboard/accessibility opening, `show(below:origin:)` calls `makeFirstResponder(playButton)` itself; do not rely on `initialFirstResponder`. Respect any refused focus request under system settings. Mouse opening clears reused control focus and shows no focus ring.

## Route keys in the panel

Extend FM-57’s `handleLocalEvent(_:)`: evaluate `MenuPanelPolicy` first and apply its dismissal/consumption decision. Consumed Escape returns immediately. Only a passed-through key-down belonging to the panel enters the panel’s keyboard-action function, with the focused control, key, and modifiers as inputs. Execute its decision once; return nil only when handled, otherwise return the original event. Test this order and other-window pass-through with real events and exact policy results. Do not add competing key overrides to the controls.

- Space retains native button/switch activation. Return invokes the focused button/switch through `performClick`, or opens the focused chooser; it does nothing special on the slider. Never activate a different default button.
- On the slider, unmodified Left/Down subtract five percentage points and Right/Up add five; clamp at 0–100%. Home/End select 0%/100%. Invoke the existing persistence callback once and update the percent label. Keep native accessibility increment/decrement.
- On the chooser, Down Arrow or Return invokes its native menu-opening action; Space remains native. The pull-down button owns menu tracking and receives focus back if the panel remains visible.
- During menu tracking, AppKit handles arrows, type selection, Return, and Escape. Escape cancels only the menu; a subsequent panel Escape dismisses the panel. Do not route menu-tracking events into panel shortcuts.
- Leave Command/Control/Option combinations and VoiceOver navigation to AppKit. Shift-Tab stays native. Command-Q quits; Command-W closes the panel or a closable Code FM window.

## Expose each row once

Title the native panel “Code FM controls”. Exclude decorative icons, dots, duplicate labels, backgrounds, and shortcut pills from accessibility. Static playback status remains readable outside the key loop. Preserve full station names even when visible text truncates.

| Row or element | Role and label | Value and action |
| --- | --- | --- |
| Playback status | Static text, “Playback status” | Playing, Loading, Stopped, or Offline; no action |
| Playback button | Button, “Pause” when playing, “Stop” when loading, “Play” when stopped, “Retry playback” when offline | No value; press invokes existing toggle |
| Station chooser | Pull-down pop-up button, “Station” | Current station plus “Offline” when applicable; show-menu opens its menu |
| Station menu entries | Native menu items with full station names | Current station checked; press selects; genre headings disabled |
| Random / Open Stream Library | Menu items, “Random station” / “Open Stream Library…” | No value; select random / open Settings at Library |
| Volume | Slider, “Volume” | Numeric 0–1 with percent description; set/increment/decrement persists volume |
| Play at Start | Switch, “Play at Start” | Authoritative off/on; press toggles |
| Start at Login | Switch, “Start at Login” | Actual SMAppService off/on after registration and resync; press toggles |
| Enable Global Hotkey | Switch, “Enable Global Hotkey” | Off/on after registration or rollback; press toggles |
| Configure Hotkey | Button, “Configure Hotkey” | No value; shortcut with spoken modifier names in help; opens General Settings |
| About | Button, “About Code FM” | No value; opens About |
| What’s New | Button, “What’s New” | No value; version in help; opens What’s New |
| Quit | Button, “Quit Code FM” | No value; press quits; Command-Q is a real menu shortcut |

Rebuild the chooser’s menu in `menuNeedsUpdate(_:)` using current catalog, health, and selection. This replaces custom `menu.popUp(...)`. Preserve the visible “🎲  Random” title and set its accessibility label to “Random station”. Use `indentationLevel` instead of space-padding station titles. Synchronize the pull-down’s visible title and accessible station value explicitly; retain existing playback callbacks.

Keep switch values truthful after denied login registration or failed hotkey registration. Notify accessibility only when values change. The macOS 15 probe reports `NSSwitch` as `AXButton` with subrole `AXSwitch`; do not force a checkbox role.

## Give the status button explicit actions

First attach an `NSAccessibilityCustomAction` named “Show Code FM controls” using `setAccessibilityCustomActions`. Its handler calls a dedicated secondary-action method, independent of `NSApp.currentEvent`. Label the status button “Code FM” with playback state as its value. Accessibility show-menu, accessibility press, keyboard activation, and `performClick` open the panel instead of toggling playback. Repeated accessibility opening is idempotent.

Replace `handleClick`’s current-event branching with separate mouse and secondary-action paths in `StatusBarController.swift`. A mouse adapter receives the actual event: any click with Control held opens/toggles the panel, regardless of other modifiers or mouse button; right-click does the same. Plain left-click and other non-Control left-click modifiers retain playback toggling. Test Control-Option, Control-Shift, and Control-Command explicitly.

Use click gesture recognition on the button for mouse activation. Capture modifiers from the delegate’s `shouldAttemptToRecognizeWith` event argument, available on macOS 13, and delay native mouse-button delivery to prevent duplicate activation. The ordinary button target/action is the secondary path for nonmouse activation. Do not use the newer gesture recognizer `modifierFlags` property. Verify one action per click before expanding this integration.

Control-F8 (or Fn-Control-F8) focuses system status items; the system owns those keys. Test the press/show-menu/`performClick` activation it delivers; do not assume the app receives Down Arrow there. VoiceOver’s Actions rotor exposes the custom action. An accessibility adapter is a fallback only if this custom action or the required system activation route proves unusable; obtain coordinator review of that fallback. No runtime class replacement or swizzling.

## Activate for keyboard and accessibility opening

Pass an explicit origin into `show(below:origin:)`. For keyboard/accessibility opening, activate Code FM first, then order the panel key and call `makeFirstResponder(playButton)` there. If activation completes asynchronously, finish opening after `didBecomeActiveNotification`. Announce the focused element if needed. Mouse opening stays nonactivating and clears reused control focus.

Activation is not deactivation: observe Code FM’s `didResignActiveNotification` with `object: NSApp`, never another app’s notification or `didBecomeActive`. Preserve FM-57 dismissal on subsequent key loss, clicks elsewhere, and Code FM deactivation. Opening after activation prevents dismissal during that transition. Test both first and repeated accessibility opening from another foreground app; prove actual VoiceOver focus entry.

## Install menus without breaking recording

In `Sources/main.swift`, install `app.mainMenu` after creating NSApplication and setting accessory activation policy, before `app.run()`. Add “Quit Code FM”, Command-Q, targeting `NSApplication.terminate(_:)`, to the application submenu. Add “Close Window”, Command-W, with nil target for responder-chain `performClose(_:)` routing, to the Window submenu. Add no Dock icon or global shortcut.

The panel implements `performClose(_:)` using its dismissal path. Enable Close Window for this panel or a closable Code FM window. Settings, About, and What’s New retain standard window closing. Test commands after both mouse and accessibility opening.

While recording, `HotkeyRecorderView.performKeyEquivalent(with:)` captures keys through its validation/persistence path and returns true before the main menu handles them; otherwise defer to `super`. Share capture logic with `keyDown` to prevent duplicate writes. Preserve FM-59’s merged cancellation and validation behavior. Recording Command-Q or Command-W must store the hotkey without quitting or closing Settings.

## Verify the built app with Orca

Run all four repository gates after the pure move and after behavior changes. Unit tests cover the configured key chain, exact key-routing order, click classification, labels/values, and recorder key equivalents. FM-57’s direct resign-key and notification tests prove handlers, not OS event delivery.

The coordinator runs this procedure muted. Set volume to zero before playback actions, and quit older Code FM instances so the selector resolves the new build. Use fresh indexes from `result.snapshot.treeText`. The panel appears in the tree only while open.

1. Build: `~/.agents/sandbox/swift-sandboxed exec ./Scripts/build-app.sh`.
2. Launch that bundle: `orca computer launch-app "$PWD/build/Code FM.app" --json`.
3. Read status access: `orca computer get-app-state --app com.johncioni.codefm --no-screenshot --json`. Find “Code FM” and the advertised “Show Code FM controls” action. Missing status access or a missing action fails this early integration check; a right-click is not proof of accessibility entry.
4. Open via the custom action: `orca computer perform-secondary-action --app com.johncioni.codefm --element-index <status_index> --action 'Show Code FM controls' --no-screenshot --json`. Substitute the fresh index and exact advertised action name.
5. Read the open panel: `orca computer get-app-state --app com.johncioni.codefm --no-screenshot --json`. If multiple windows exist, use `list-windows` and pass the panel’s `--window-id` on later reads/actions. Record the tree and compare the table; an action-success response alone does not prove opening.

Expected tree, using the coordinator’s macOS 15 probes; a dash means no special subrole/value is required:

| Element | Role | Subrole | Label | Value | Actions |
| --- | --- | --- | --- | --- | --- |
| Playback/action buttons | AXButton | — | Playback-state label / row label | — | AXPress |
| Each switch | AXButton | AXSwitch | Its row label | 0 or 1, authoritative state | AXPress |
| Station pull-down | AXPopUpButton | — | Station | Current station, plus Offline if applicable | AXShowMenu |
| Volume | AXSlider | — | Volume | 0–1, percent description | AXIncrement, AXDecrement; value settable |
| Playback status | AXStaticText | — | Playback status | Current playback state | None |
| Status button | Native status-button role | — | Code FM | Playback state | Show Code FM controls; press opens panel |

Exercise every row action and inspect values, including denied login registration, failed hotkey registration, volume endpoints, and station selection. Confirm no decorative duplicates. With Keyboard Navigation on, traverse the full loop both ways; with it off, verify platform traversal and VoiceOver access to every control. Check Return/Space, five-point slider steps, Home/End, chooser Down Arrow, menu cancellation/selection, and focus rings after accessibility opening but not mouse opening.

Verify right-click, Control-click with each modifier combination, ordinary left-click, repeated custom action, status-menu keyboard activation, and VoiceOver focus from another app. Recheck Offline on first open, other-window clicks, real Command-Tab, and Escape in menu, panel, and Settings. Verify Command-Q/Command-W in panel and auxiliary windows, then record each as a hotkey without triggering a menu command. Record macOS 15 evidence and the macOS 13 coverage gap in the PR.

## Risks and review boundaries

Compare native control spacing and focus rings with long names and increased contrast. Status gesture interception and accessibility activation need early runtime proof; fallback design requires review. Nonactivating-panel command routing and menu tracking can affect FM-57 dismissal, so failures block release. Coordinate ownership of StatusBarController and post-FM-59 HotkeyRecorderView before building; this spec authorizes no implementation now.
