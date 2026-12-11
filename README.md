# Zoomly for Mac

A native Swift screen recorder with auto zoom, built for the Mac App Store.
It contains **no Recordly code**: every file here is new.

## What it does (stages 1 to 3)
- Records your main screen to `~/Movies/Zoomly` (60 fps, full Retina resolution).
- Tracks clicks with Input Monitoring, the permission App Store apps are allowed to use.
- Plays the recording back with **auto zoom that starts the moment you click**.
- **Exports the zoomed video to MP4** next to the original, with a progress bar.
- **Style:** gradient, colour or picture backgrounds, with padding, rounded corners and a shadow. The preview and the export use the same renderer, so they always match.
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
| `Zoomly/Exporter.swift` | Saves the finished video as a new MP4 |
| `Zoomly/FrameRenderer.swift` | Draws each frame: background, shadow, rounded zoomed screen |
| `Zoomly/FrameStyle.swift` | The style settings, built-in gradients and your own pictures |
| `Zoomly/StylePanel.swift` | The Style sidebar |
| `Zoomly/ZoomlyApp.swift` | App start, menu bar icon and relaunch helper |
| `ZoomlyTests/ZoomEngineTests.swift` | Tests for the zoom timing |
| `project.yml` | The project description XcodeGen turns into `Zoomly.xcodeproj` |

## Coming next
- **Stage 4:** timeline with zoom blocks you can drag, stretch, delete and add.
- **Stage 5:** library of all your recordings.
- **Stage 6:** floating record bar.
- **Later:** pop-ups, arrows, sound effects, webcam and microphone.
