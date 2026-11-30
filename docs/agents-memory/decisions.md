# Decisions

Newest first. Format and rules: `README.md` in this directory.

## 2026-11-30 Native panel controls; two input paths for the status item

Panel rows are native AppKit controls, labelled on their cells, and Tab follows
the system Keyboard Navigation setting. Status-item mouse clicks go through a
local monitor that classifies by event type; keyboard and VoiceOver open the
panel via the "Show Code FM controls" action and activate the app. PR #83.

## 2026-11-30 Ship the zip that build-app.sh writes

`Scripts/build-app.sh` installs resources at 644, signs ad-hoc with the
hardened runtime (no `--deep`), and writes `build/Code-FM-<version>.zip` with
`ditto --norsrc`. Upload that zip: a Finder zip of a 0700 icon broke 1.4.6.
PR #82.

## 2026-11-29 The YouTube player refuses recordings and only loads its own page

A video that starts playing but reports `isLive === false` for the station's
own `video_id` is a failed load (fallback or Offline); a missing or throwing
`getVideoData` counts as live. The web view loads only `https://codefm.app`
once per view, and sub-frames only from YouTube and Google hosts. PR #80.

## 2026-11-29 A late cue or stop never ends a newer play request

The player page keeps `playWanted`, which only stop and a real PAUSED clear, so
the cue from a stop that lands after a new play re-issues play. Swift ignores
stops tagged `cued` or `command` while a play is requested. PR #80.

## 2026-11-29 The global hotkey has no default shortcut

Turning the hotkey on with no shortcut opens the recorder (John, 2026-11-29).
Users who had the old unsaved ⌘⇧P enabled keep it, saved. Stored shortcuts keep
working as stored; only new recordings need ⌘ or ⌃. PR #81.

## 2026-11-29 Which catalog refreshes may start an Offline station

The catalog also refreshes when the station goes Offline, on wake or network
return, and every 6 hours. Only the launch fetch and the refresh the station's
own Offline sets off may start audio on an Offline station; the others apply
the update silently (John, 2026-11-29). PR #79.

## 2026-11-29 A YouTube consent page or sign-in wall is no answer

A page without player data, or with `LOGIN_REQUIRED` (bot checks), says nothing
about the stream, so health stays as it was. A private pinned video also reads
`LOGIN_REQUIRED`; the channel fallback or playback settles it. PR #79.

## 2026-11-29 Retry dropped playback on reconnect, never after sleep

`StreamPlayer`'s reconnect retry is the one deliberate start from Offline,
an exception to the 2026-10-08 rule requiring an active attempt. It requires
an awake Mac and `wantsPlayback`. Sleep ends the request; wake never resumes
audio (John, 2026-11-29). PR #76.

## 2026-11-29 Station health changes only on a definite server answer

A no-answer probe (offline, timeout, 429, 5xx) keeps health as it was, never
overrides a definite answer, and queues a re-check on reconnect or wake. The
YouTube fallback hides a station only if both URLs definitely fail; a
provisional launch pick isn't replaced by a no-answer station. PR #75.

## 2026-11-29 The catalog on main must stay readable by every installed build

Every installed build reads `streams.json` from `main`. Builds after 1.4.6
reject an unknown `schemaVersion` and keep their catalog, but 1.4.6 and
earlier ignore it and crash on a catalog with no entry they can decode, so
keep entries they can read or bump `schemaVersion` only alongside them. PR #74.

## 2026-10-08 Which automatic station swaps keep the play request

A refresh reload and the provisional launch pick's replacement or removal
autoplay on `StreamPlayer.wantsPlayback`: the request survives a failure
(#30, FM-18), not a YouTube self-pause (only YouTube can tell the two apart).
An established station's removal needs loading or playing. PRs #42, #45, #47.

## 2026-10-08 Sync codefm-website after every app release

Nothing syncs the site's `content/` on its own: someone runs that repo's
`scripts/sync-content.sh` and merges the PR. It lapsed from 1.3.2 to 1.4.4,
leaving a stale changelog and the 19-station catalog. John asked for a sync
after 1.4.4; do one after each release. johncioni/codefm-website#52.

## 2026-10-08 YouTube-source autoplay needs an active attempt, not just intent

Play intent outlives an offline station or a YouTube self-pause, so the
process-exit rebuild and the channel lookup's reload, keyed on intent alone,
could start audio on a station shown offline or stopped: both also need
`.loading` or `.playing`. Silent reloads are not bound. PRs #37, #43.

## 2026-10-08 Follow a channel's /live page only to a live broadcast

A channel's /live page features one of its concurrent streams, and serves an
upload or past stream when nothing is live. The app switches only to a
current broadcast, and a station on a channel with several live streams
needs `"liveFallback": false` in `streams.json`. PRs #36, #37.

## 2026-10-08 Play intent comes from StreamPlayer's commands, not source states

The play request is set only where the app asks to play or stop
(`StreamPlayer.togglePlayback`, `stop`, `load`). Inferring it from source
callbacks failed: a failed AVPlayer item also emits `.stopped`, in either
order with `.offline`, so a 1.4.1 launch replacement went silent. PR #30.

## 2026-10-07 Releases ship ad-hoc signed until John adds a Developer ID

John chose ad-hoc signing for v1.4 and will add a certificate later, so
release notes must give the first-launch Gatekeeper steps (Open Anyway in
Privacy & Security on macOS 15+, right-click > Open on 13 and 14). Developer
ID plus notarization changes the release steps, not the source. PR #28, v1.4.

## 2026-10-07 The README changelog heading is a codefm.io contract

codefm-website syncs the README's `## Changelog` section, and its parser
(`src/lib/changelog.ts`) sees only `### <version> — <YYYY-MM-DD>` headings
(em dash): a new entry headed otherwise vanishes and the old release stays
"latest". `WhatsNewWindow.swift` has a separate copy to update too. PR #28.
