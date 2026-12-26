# HeadPlay

Control Spotify with your head. HeadPlay reads head movement from AirPods and other
motion-capable headphones, recognizes a deliberate nod, and skips the track.

| Gesture | Default action | |
| --- | --- | --- |
| Nod | Next track | On |
| Double nod | Play or pause | On |
| Head shake | Previous track | Off until calibrated |

## What has and has not been verified

The recognizer, calibration, settings, sensor-status logic, ride log and Spotify Web API client
have automated tests, all on **simulated** motion and stubbed network replies.

These still need a real iPhone, headphones and Spotify account:

- recognition accuracy on real head movement, with and without a helmet
- head movement continuing to arrive with the phone locked
- Spotify sign-in, App Remote and skipping against the live service

[docs/DEVICE_TESTING.md](docs/DEVICE_TESTING.md) is the checklist. Diagnostics in the app measures
what happens in the background, so you do not have to guess.

## Requirements

- Xcode 26 or later, and an iPhone on iOS 17 or later
- Headphones that report head movement: AirPods Pro, AirPods Max, AirPods 3 or later, some Beats.
  Other Bluetooth headphones play audio but give iOS no motion data, and HeadPlay says so.
- Spotify Premium, which Spotify requires for control by other apps

## Run it

1. `cp Config/Local.example.xcconfig Config/Local.xcconfig`
2. Fill in a bundle ID of your own and your Spotify client ID. See [docs/SPOTIFY_SETUP.md](docs/SPOTIFY_SETUP.md).
3. Open `HeadPlay.xcodeproj`. Xcode downloads the Spotify SDK on first open.
4. Under Signing & Capabilities, choose your team. A free Apple account works; those builds expire after 7 days.
5. Connect your iPhone, turn on Developer Mode (Settings > Privacy & Security), select it, and press Run.
6. If iOS blocks the first launch, trust yourself in Settings > General > VPN & Device Management.

To work on the interface in the simulator, which has no headphone sensor, add the launch arguments
`-simulateMotion YES`. Debug builds only; screens showing scripted motion are labelled.

## Test

Product > Test in Xcode, or the core alone:

    swift test --package-path Packages/HeadPlayCore

## How it fits together

    Packages/HeadPlayCore      No UIKit, Core Motion or Spotify SDK, so all of it is testable
      Motion/                  Filtering, stroke detection, recognition, calibration, sensor status
      Playback/                Sign-in (PKCE), Web API client, choice of transport
      Diagnostics/ Ride/       Background measurement, recordings, ride totals
      HeadPlaySimulation       Synthetic head motion for tests and debug builds
    HeadPlay
      App/                     Entry point, and AppModel, which connects the parts
      Motion/                  Core Motion and audio route adapters, MotionEngine
      Spotify/                 App Remote, keychain, SpotifyController
      Ride/                    Core Location
      UI/                      Screens and components

`project.yml` is the source of the Xcode project. After changing it, run `xcodegen generate`.

### Recognizing a nod

1. **Clean.** Invalid readings are dropped and gaps restart the stream. Gravity resolves rotation into
   pitch, yaw and roll whatever the rider's posture. A 6 Hz low-pass filter follows, and vibration is
   estimated separately to raise the detection threshold on a rough road.
2. **Find strokes.** A stroke is one continuous rotation in one direction.
3. **Check the shape.** A nod is a stroke and an immediate return of similar size, about the ear-to-ear axis,
   from a settled head. Size, speed, symmetry, purity, timing and signal-to-noise combine into a confidence.
   A shake needs three alternating strokes, which a look over the shoulder does not have.
4. **Wait briefly.** Confirmation comes about 0.55 s after the nod, or 0.35 s with double nod off. That wait
   tells one nod from two and rejects bobbing to the music.

Calibration measures five of your nods and sets the thresholds, and the direction, from them. When in doubt
the recognizer does nothing: a missed nod costs less than an unwanted skip.

### Running with the phone locked

iOS suspends apps shortly after they leave the screen, and has no background mode for motion. HeadPlay
therefore does not claim to listen all the time. When you **start a ride** it records distance and speed with
Core Location, and iOS keeps an app running while it uses background location. You start and end it, and iOS
shows its location indicator throughout. Ending the ride ends background running.

Spotify asks apps to close App Remote in the background, so commands then go through Spotify's Web API and need
an internet connection. On screen, App Remote is used when Spotify is awake.

If you plan to publish on the App Store, know that review guideline 2.5.4 limits background modes to their intended
purpose. The ride log is a real feature, but approval is Apple's decision.

## Privacy

No analytics and no server. Spotify tokens stay in the keychain on this iPhone. Rides are saved as totals only,
never as a route. Recordings and diagnostics leave the phone only if you share them.
