# Calls, room voice and game sharing

Transport, who sends to whom, and what a call is: Burrow's `docs/media.md`. This file is Potoo's side. Nothing below is built yet.

- **One owner of sound.** A module `PotooVoice`, above the engine's session, owns the microphone and, while a call or room voice runs, the app's audio session. Talking goes on when a game starts or ends.
- **Listening changes nothing for a game.** The microphone opens only on unmute. Until then the session stays `.playback` as the engine sets it, and voices play beside the game.
- **The route decides how the microphone opens, with no setting**, and the page names the microphone in use:

| Sound comes out of | Session | Apple's voice processing |
|---|---|---|
| The device's speaker | play and record, voice chat | on, other audio lowered as little as possible |
| Bluetooth headphones | play and record, default mode, A2DP only, the device's own microphone | off, because it brings back the hands-free profile and call-quality game sound |
| Wired or USB headphones | play and record, default mode | off, no echo to remove |

- **The engine gives up the session when asked.** nxnative sets `.playback` itself at a game's start and after interruptions, which would close an open microphone. It gets a switch that leaves the session to the app. Potoo asks a game's framework whether it has it; with an older build people can listen, and unmuting says the game needs an update.
- **Echo of the game** depends on whether Apple's processing removes sound the game plays through its own audio unit. Apple says such sound is mixed in and lowered, not whether it is removed. If a phone shows it isn't, the engine hands its mix to `PotooVoice`, which plays it. Sharing a game's sound needs that same tap.
- **Mac games are apps of their own.** Voice runs in Potoo; the game's sound is other audio to it.
- **In the background** voice goes on with the audio background mode. A shared game stops there, since iOS stops the GPU: viewers read that the player left the game, and every guest's buttons are released.
- **States people see:** connecting, direct, through a relay, reconnecting, and a reason when it fails; who is talking on their seat; Mute as the toggle `GlassCircleLook` describes, on the room's page and in the in-game menu, always in the same place.
- **A shared game's picture comes from the engine**, never the screen, so nothing else can be in it: VideoToolbox HEVC, H.264 where that is missing. Engines Potoo doesn't build are captured by window with ScreenCaptureKit.
- **Guest input** is the whole pad state with the last few, as datagrams, only into a pad the player gave that guest. After 150 ms of silence everything is released.

## Checked on a real iPhone before it is promised

| What | Before |
|---|---|
| Game sound and echo with the microphone open: speaker, then Bluetooth headphones | unmuting ships |
| A call from Wi-Fi to mobile and back, on mobile, and through a relay only | calls ship |
| Answering from the background with sound both ways | calls ship |
| 20 minutes of a heavy game while encoding 1080p60: frame rate, heat, battery | game sharing ships |
