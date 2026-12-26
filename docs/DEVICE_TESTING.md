# Test on a real iPhone

Nothing here can be proved in a simulator. Do it at a standstill, before riding.

Install from Xcode, then **stop the debugger and open HeadPlay from the Home Screen**. With Xcode attached, iOS
does not suspend the app, and background tests pass when they should not.

## Sensor

- [ ] Allow Motion & Fitness. With headphones in, Head movement says Receiving.
- [ ] Diagnostics shows a steady rate, usually about 25 readings a second.
- [ ] Looking down makes the trace dip. If it rises, calibrate; HeadPlay learns the direction.
- [ ] Headphones out: Interrupted or No headphones. Back in: Receiving again by itself.
- [ ] Headphones without motion support: Not supported after 8 seconds.

## Gestures

Wear the helmet you ride with.

- [ ] Calibrate. Consistency is Good.
- [ ] 20 deliberate nods, pausing between them. Count how many register.
- [ ] 5 minutes of normal movement: mirrors, shoulder checks, the speedometer, talking. Count false triggers.
- [ ] Nod along to a song. It should not skip.

If results are poor, use Diagnostics > Record head movement, share the CSV, and replay it in a test with
`MotionRecording(csv:)`. That is the way to tune against real movement.

## Spotify

- [ ] Connect, then use each Test button on the Spotify screen.
- [ ] Turn on Airplane Mode with Bluetooth on and HeadPlay off screen. A nod fails and Diagnostics says why.

## Locked phone

This is the test that matters most. HeadPlay's approach rests on one developer's published measurement on the
[Apple forums](https://developer.apple.com/forums/tags/core-motion): on iOS 26.5.2, device motion from the
*iPhone* sensor kept 99.5% of its callbacks in the background with a location session, and 0.16% without.
Nobody has shown the same for *headphone* motion here, so measure it.

1. Play a song in Spotify, open HeadPlay, and choose **Start ride**.
2. Lock the phone, put it in your pocket, and wait two minutes. Nod every 20 seconds.
3. Unlock, open HeadPlay, and look at Diagnostics > With the screen off.

- [ ] It says "Head movement kept arriving", with a longest gap under 3 seconds.
- [ ] Gestures and commands match your nods, and the tracks changed.
- [ ] Repeat for 30 minutes. Note battery use.
- [ ] Repeat without a ride. It should say "Head movement stopped". That is expected.
