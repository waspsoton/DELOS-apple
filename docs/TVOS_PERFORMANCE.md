# Apple TV performance pass (2026-12-21)

Scope: the tvOS client of DELOS for Apple, on top of `main` at `f5b0cc5` (the commits for #102 that moved the ambient
motion outside SwiftUI, lowered the Apple TV interface to 1× and added `LiteLook`). No measurement below was taken on
Apple TV hardware in this pass; the numbers in the upstream commits and in #102 are the maintainer's, quoted only as
context. Everything in this document that is new is verified by reading, arithmetic on pixel counts, or the repository
checks that run without Xcode.

Branch: `chore/tvos-performance-optimisation` (renamed from `perf/tvos-performance-optimisation` to pass
`tools/hooks/check-branch-name.sh`).

## Baseline

- `main` at `f5b0cc5`: `sh tools/test.sh` is the full check (Swift package tests, core counter test, iOS/tvOS/macOS builds,
  repository tools). It needs macOS 26 and Xcode 27.2; it was not run here (no Xcode on this host).
- Upstream context from #102 and the commit messages: the 1× interface on Apple TV, the Metal animated background with
  dynamic resolution, and the lighter Home cover look were added to recover frame rate on Apple TV 4K and Mac.
- Pre-existing repository failures, checked in a clean worktree at `f5b0cc5` (unchanged by this branch):
  `tools/docs/check_links.py` exits 0; `tools/docs/check_platform.py` exits 1 (README names Android on lines 4, 5, 39);
  `tools/ui/check_glass.py` exits 1 (`DelosUI/MacUpdates.swift:386`); `tools/l10n/check_usage.py` exits 1 (6 catalog
  problems: two `WelcomeIntro.swift` keys and four `discord_presence_*` entries). The same exits happen on this branch.

## Findings

- **Interface scale on Apple TV.** `TVInterfaceScale` draws the interface at 1× by overriding the window's
  `displayScale`, but two Core Animation layers still used `window.screen.scale` (2 on a 4K TV):
  `AmbientMetalView` (the animated background's `CAMetalLayer`) and `PulseOutlineView` (the online pulse shape). The
  background therefore drew a 3840 × 2160 drawable (before `AmbientResolution`) and the pulse rasterized its path at 2×,
  both four times the pixels the 1× interface shows.
- **Game background decode on Apple TV.** `HomeArt` decoded a SteamGridDB or bundled hero at 2560 pixels on the long
  side everywhere. The rendered background is at most `HeroRender.sharpWidth` (1600) unblurred and 420 with the default
  blur; on Apple TV the interface is 1×, so 2560 was more than the screen can show.
- **Animated artwork, caching and video.** Home and Artwork already stop animated tiles that are off screen, pause them
  in the background, and use one shared clock; decoded images are bounded by `MemoryCache` (96 MiB decoded, 64 MiB
  rendered). The stream path (Metal renderer, `DisplayRefreshPlanner`, `FrameRateRange`, display criteria on tvOS) was
  left alone. Two items remain possible future work, not changed here: the Canvas backgrounds (Aurora, Tide, Silk) still
  tick through a SwiftUI `TimelineView` at 60 fps on tvOS (the default Contour and the shader backgrounds use Metal), and
  every visible animated Artwork tile still runs its own SwiftUI `TimelineView` because the tile can sit inside the
  edge-dissolve layer effect.
- **Input.** tvOS uses the system focus engine for directions and Select; `MenuInput` only adds the buttons tvOS has no
  event for. The 50 ms Play/Pause settle window is deliberate (issue #54) and was not changed.

## Changes

1. `UIWindow.interfaceDisplayScale` (`TVInterfaceScale.swift`) returns 1 on tvOS and `screen.scale` elsewhere.
   `AmbientMetalView` and `PulseOutlineView` use it instead of `window.screen.scale`. Expected effect: 4× fewer pixels
   and memory for the animated background's drawables (about 25 MB instead of 100 MB for three 1080p drawables, before
   `AmbientResolution`) and 4× fewer rasterized pixels for the pulse shape; no visual change at 1×.
2. `HomeArt.heroPixels` (`GameArt.swift`) caps the decoded hero at `HeroRender.sharpWidth` (1600) on tvOS, unchanged
   (2560) elsewhere, for SteamGridDB and bundled artwork. Expected effect: about 61 % fewer pixels decoded per hero
   (2.56× fewer), with the same picture because the unblurred render is 1600 wide and the blurred one 420.

## Self-review

- **Scaling.** The background shader takes points and the pixels-per-point value (`u[2]`) from
  `layer.contentsScale × AmbientResolution.scale`. The drawable is now `view points × 1 × resolution.scale`, so
  `in.position.xy / u[2]` is still the position in points. Geometry, line widths and canvas scale are unchanged; only
  the drawable is smaller and Core Animation scales it up to the window, exactly like the SwiftUI 1× interface.
  `PulseOutlineView` now rasterizes its path at 1× in points; the path coordinates do not change. iPhone, iPad and Mac
  keep `screen.scale` (Mac keeps `backingScaleFactor`).
- **Visual quality.** The unblurred hero is rendered at `HeroRender.sharpWidth` (1600) from a source decoded at 1600,
  so no output pixel is lost; the default blurred hero is 420 wide. A 4K SteamGridDB hero decoded at 1600 is still
  downsampled before rendering, so edges stay smooth. No colour, gradient, opacity, layout or animation changed.
- **Memory.** The background's three drawables fall from 3840 × 2160 × 4 bytes each to 1920 × 1080 × 4 bytes each at full
  resolution (about 100 MB to 25 MB), and the decoded hero bitmap is about 2.56× smaller until evicted from the existing
  96 MiB cache. No new cache or retained object was added.
- **Compilation risk.** `interfaceDisplayScale` is internal to DelosUI and uses UIKit only under `canImport(UIKit)`;
  the macOS branch of both views still uses AppKit's `backingScaleFactor`. `HomeArt.heroPixels` is MainActor-isolated like
  the methods that read it. Swift 6 strict concurrency is not checked here (no Swift toolchain).
- **Regressions found.** None in the diff. A cosmetic note: the doc says "Apple TV" for the platform name as the rest of
  the repository does.

## Validation

Done on this host:

- `python3 tools/docs/check_links.py` passes on the branch.
- Repository failures listed under Baseline are identical at `f5b0cc5` and on this branch.
- Commit message and branch-name hook test suites pass; the branch name passes `check-branch-name.sh`.

Not run here (requires Xcode on macOS): Swift package tests, iOS/tvOS/macOS builds, the tvOS simulator.

### Xcode validation on the fork

The upstream CI policy is not changed: `.github/workflows/build.yml` in this branch stays as it is (release tags only,
no manual start). The fork `GENIEIZONE/DELOS-apple` already uses a manual `workflow_dispatch` workflow
(`unsigned-ipa.yml`, `runs-on: xcode-27`). The simplest route is one more fork-only workflow on the fork's `main`,
never on the upstream branch:

1. In the fork's `main` on GitHub, add `.github/workflows/verify-tvos-perf.yml` with the workflow below (Add file →
   Create new file). This is a fork change only; do not include it in the pull request to upstream.
2. After approval to push, push this branch to the fork:
   `git push https://github.com/GENIEIZONE/DELOS-apple.git chore/tvos-performance-optimisation`.
3. Fork → Actions → **Verify tvOS performance branch** → Run workflow → ref `chore/tvos-performance-optimisation`.
   The job runs the Swift package tests and the tvOS Simulator, iOS Simulator and macOS builds from `tools/test.sh` as
   separate steps (the repository tools step is left out because of the pre-existing failures above).
4. Note: the fork's `main` is at `a7849d4e` (16 December), five days behind upstream `f5b0cc5`; pushing this branch to
   the fork brings the current history, but update the fork's `main` if the workflow should use newer files.
   `runs-on: xcode-27` is the label the fork already uses for `unsigned-ipa.yml`.

```yaml
name: Verify tvOS performance branch

on:
  workflow_dispatch:
    inputs:
      ref:
        description: Branch or commit to verify
        required: true
        default: chore/tvos-performance-optimisation

permissions:
  contents: read

jobs:
  verify:
    runs-on: xcode-27
    timeout-minutes: 60
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
        with:
          ref: ${{ inputs.ref }}
          submodules: recursive

      - name: Toolchain
        run: |
          XC=$(ls -d /Applications/Xcode_27*.app | sort -V | tail -1)
          echo "Using $XC"
          sudo xcode-select -s "$XC"
          xcodebuild -version
          swift --version
          xcodebuild -downloadComponent MetalToolchain

      - name: Package tests
        run: cd Packages/DelosKit && swift test --quiet

      - name: Core video statistics test
        run: sh ThirdParty/delos-common-c/tools/rtp_video_stats_test.sh >/dev/null

      - name: tvOS Simulator build
        run: |
          xcodebuild -quiet -project DELOS.xcodeproj -scheme DELOS -configuration Debug \
            -destination 'generic/platform=tvOS Simulator' -derivedDataPath /tmp/delos-dd build
          tv=/tmp/delos-dd/Build/Products/Debug-appletvsimulator/DELOS.app
          otool -L "$tv/DELOS" $(ls "$tv/DELOS.debug.dylib" 2>/dev/null) | grep -q '/AVKit.framework/' \
            || { echo "The tvOS app does not link AVKit"; exit 1; }

      - name: iOS Simulator build
        run: |
          xcodebuild -quiet -project DELOS.xcodeproj -scheme DELOS -configuration Debug \
            -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/delos-dd build

      - name: macOS build
        run: DELOS_MAC_DERIVED_DATA=/tmp/delos-dd-mac sh tools/mac.sh build
```

Do not add a manual trigger to upstream `.github/workflows/build.yml` without the owner's approval.

## Physical Apple TV 4K before-and-after checklist

Build two Release builds with the same signing setup (set `Config/Local.xcconfig` from `Local.example.xcconfig` with
your team id): **baseline** at `f5b0cc5` and **candidate** at `chore/tvos-performance-optimisation`. Install both on the
same Apple TV 4K (tvOS 18 or newer) and use the same TV input settings for both runs (first with Match Content off, then
with Match Dynamic Range on for the stream). Record the Apple TV model, tvOS version, TV mode, and whether the interface
is 1920 × 1080 points at 1×.

Preparation on the Apple TV:

- Settings → Appearance: background **Contour**, then **Nebula**; game background on with blur **5** (default), then
  blur **0**; "Game background opacity" 80 %, "Match the app's colors" on; reduced motion off.
- A SteamGridDB key (Settings → Covers) with a library of at least 12 games, two or more with animated covers and one
  game with an animated hero and a wide 4K hero image; one paired PC online; Siri Remote and a game controller paired.

For each build, in this order:

1. **Home at rest (60 s).** Open the library, leave the focus still. With Instruments attached (Metal System Trace and
   Allocations, or Xcode's GPU and memory gauges): record frames per second, main-thread use, GPU time, the animated
   background's drawable size, and the app's memory footprint. Expected candidate: drawable about 1920 × 1080 × the
   dynamic resolution (not 3840 × 2160 ×), lower memory, same or better frame rate. Repeat for Nebula and for blur 0.
2. **Focus movement.** Hold Right on the Siri Remote for 5 s, then hold Right on the controller for 5 s, on Home.
   Record frames per second, the worst gap, and main-thread use. Repeat on Settings, Artwork and the stream menu.
3. **Visual comparison.** Take screenshots (or pause video) of: the start screen's online pulse and focused cover pulse,
   Home's focused cover glow/ring/chip, and the hero background at blur 5 and blur 0. Compare baseline and candidate at
   viewing distance and side by side: pulses must match in shape and phase; the background and hero must not look
   blurrier or shifted; colours, brightness and layout must match.
4. **Hero decode.** On Home, step the focus through 10 different games with hero backgrounds at blur 0, then at blur 5.
   In Instruments (Time Profiler, ImageIO) record the per-game decode time and the memory peak; after the run, confirm
   the decoded image cache stays within its limit. Expected candidate: less decode time and memory, no visible quality
   loss.
5. **Animated artwork.** On Home and the Artwork screen, let animated covers/tiles play, scroll them off screen and back,
   then send the app to the background and return. Check smooth playback, no CPU use from hidden tiles, and that
   animated artwork stops during a stream.
6. **Stream (no change expected, regression check).** Start a 1080p60 and a 4K60 stream (HDR if the TV supports it).
   Check the stream statistics overlay and the `StreamPerf` log for frame pacing, drops and latency; open the stream
   menu over a 1× interface; verify HDR and 4K video are unchanged (the video still uses the screen's native scale).
   Repeat on baseline with the same PC, game and settings.
7. **Background and memory.** Press Home to leave the app during Home with animated artwork, return, and repeat during
   a stream. Confirm memory returns near its earlier value and the interface has no new hitch.

Acceptance: no visible change in steps 3 and 5; candidate frame rate is at least baseline in steps 1, 2 and 6; the
background drawable is about 4× smaller and memory is lower in step 1; stream pacing in step 6 matches baseline.
