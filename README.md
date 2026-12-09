# Zoomly 2.0 (native Mac app)

A from-scratch, native Swift rewrite of Zoomly, built for the Mac App Store.
It contains **no Recordly code**: every file here is new.

## What it does (stages 1 and 2)
- Records your main screen to `~/Movies/Zoomly` (60 fps, full Retina resolution).
- Tracks clicks with Input Monitoring, the permission App Store apps are allowed to use.
- Plays the recording back with **auto zoom that starts the moment you click**.
- **Exports the zoomed video to MP4** next to the original, with a progress bar.
- Runs in the App Sandbox (required for the App Store).

## Build it
1. Install Xcode (Mac App Store) and XcodeGen:
   ```
   brew install xcodegen
   ```
2. Generate the Xcode project and open it:
   ```
   cd ~/Documents/ZoomlyApp
   xcodegen generate
   open Zoomly.xcodeproj
   ```
3. In Xcode, select the **Zoomly** target → **Signing & Capabilities** → **Team**: choose your Apple Developer team.
4. Press **Cmd + R** to run. Press **Cmd + U** to run the zoom tests.

## Files
| File | What it does |
|---|---|
| `Zoomly/ZoomEngine.swift` | The auto zoom maths: when to zoom, how far, and where to aim |
| `Zoomly/ClickTracker.swift` | Listens for clicks (listen-only, Input Monitoring) |
| `Zoomly/Recorder.swift` | Records the screen with ScreenCaptureKit and saves the clicks next to the video |
| `Zoomly/ContentView.swift` | Home screen: permission checklist and the Record button |
| `Zoomly/PreviewView.swift` | Plays a recording with the zoom applied, plus the Export button |
| `Zoomly/Exporter.swift` | Saves the zoomed video as a new MP4, frame by frame |
| `Zoomly/ZoomlyApp.swift` | App start, menu bar icon and relaunch helper |
| `ZoomlyTests/ZoomEngineTests.swift` | Tests for the zoom timing |
| `project.yml` | The project description XcodeGen turns into `Zoomly.xcodeproj` |

## Coming next
- **Stage 3:** pop-ups, arrows and sound effects.
- **Stage 4:** timeline editing, backgrounds, webcam and microphone.
- **Stage 5:** App Store listing and submission.
