# Calls, room voice and game sharing

Transport, who sends to whom, and what a call is: Burrow's `docs/media.md`. This file is Potoo's side. Ringing (`CallKeeper`, `SystemCalls`) and the voice of calls, rooms and shared games (`PotooVoice`) and the screens are built; playing along without a controller isn't.

- **One owner of sound.** `PotooVoice`, above the engine's session, owns the microphone and, while a call or room voice runs, the app's audio session. Talking goes on when a game starts or ends.
- **Listening changes nothing for a game.** The microphone opens only on unmute. Until then the session stays `.playback` as the engine sets it, and voices play beside the game.
- **The route decides how the microphone opens, with no setting**:

| Sound comes out of | Session | Apple's voice processing |
|---|---|---|
| The device's speaker | play and record, voice chat | on, other audio lowered as little as possible |
| Bluetooth headphones | play and record, default mode, A2DP only, the device's own microphone | off, because it brings back the hands-free profile and call-quality game sound |
| Wired or USB headphones | play and record, default mode | off, no echo to remove |

- **The microphone is set up once per call.** Muting stops sending and leaves it open, and Apple's processing stays on once the speaker needed it, because switching it off and on again leaves the microphone empty. Headphones put on after talking over the speaker therefore keep call-quality sound until the call ends.
- **The engine gives up the session when asked** (`EngineCommand.leaveSound`). nxnative sets `.playback` itself at a game's start and after interruptions, which would close an open microphone. Once the call is over it is told to set its sound up again, since the system took the session away. With a build that can't, people can listen, and unmuting says the game needs an update.
- **Echo of the game** depends on whether Apple's processing removes sound the game plays through its own audio unit. Apple says such sound is mixed in and lowered, not whether it is removed. If a phone shows it isn't, the engine hands its mix to `PotooVoice`, which plays it. Sharing a game's sound needs that same tap.
- **Mac games are apps of their own.** Voice runs in Potoo; the game's sound is other audio to it.
- **Ringing uses LiveCommunicationKit**, which Apple tells apps to use instead of CallKit. The system's screen is on iPhone and iPad only; on a Mac a call is a notification until it rings in Potoo's own window.
- **One conversation is one call.** Two people can start at the same moment, the app and the notification extension can both hear of it, and either may be first. The first writes the call's id into the shared folder and the other takes it from there (`BellPocket.ring`). It stays there after the call was dealt with until its minute is up, so a late push of the same call doesn't ring again.
- **A call to a closed Potoo** is opened by the notification extension, which has the system start Potoo and ring. Apple allows that only to an app that may hide pushes. Without that permission the call is one notification with the ringtone.
- **A push counts as unread only when its notification is shown.** One for a call that rings already, was dealt with, or can't be taken here is hidden. Where Apple doesn't let Potoo hide pushes, a hidden one would show the push's own words, so it stays a silent notification until the system has taken a first call from the extension.
- **What the extension reported is always shown and always ended**: at the end of its 60 seconds, or at once when it is for a player who isn't open or for a call this device already dealt with. Otherwise iOS stops starting Potoo for calls. PushKit is told that a push is dealt with only after its call was reported, or iOS ends the app.
- **A reported call is checked.** Potoo has Burrow catch up and asks what became of the call: taken or declined on another device ends it silently, a caller who left makes it missed, but only 10 seconds later, when their device had time to be reached. Declining works before the call itself has arrived, and iOS keeps Potoo running until the other devices were told.
- **A call that ends makes room before the next one starts.** The system has one place for a call and one audio session, so Potoo waits up to 2 seconds until both are free.
- **No call rings for more than a minute**, whatever its sender wrote.
- **Potoo starts with its process, not with its window** (`Launch`, `PlayersModel.run`), because iOS starts it in the background for a call. While it asks who plays, or can't open, calls are ended.
- **Calls stay out of the phone's own call list**, which iCloud copies to other devices. Who called when is in the chat.
- **A room's voice is a call nobody is rung for** (`CallPlace.room`): it is connected as soon as the line is there, stays open for one person alone, and ends with the seat. A device is in one voice at a time, so taking a call leaves the room's voice. Public rooms don't offer it, since talking to strangers needs the host's switches first.
- **The system switches a call's audio session on and off**, never Potoo. A room's voice, which the system knows nothing of, switches it on itself, again once an interruption is over, and never off, because the room's game may be sounding. Answering on the system's screen starts with the microphone on, joining in Potoo starts muted.
- **In the background** voice goes on with the audio background mode. A shared game stops there, since iOS stops the GPU: viewers read that the player left the game, and every guest's buttons are released.
- **A call follows the person through the app.** One capsule (`CallBar`) stands above the tab bar, in a wide window's toolbar, or in the row of the running game, always with Mute and Hang Up at its end; the rest of it opens the sheet with everyone (`CallPage`). A chat on a small screen hides the tab bar, so it carries the capsule itself.
- **A chat says when its people are in a call** (`ChatCallBar`) and lets one join. A call's start is a quiet line in the chat, not a message with its sender's picture.
- **A room says who is in its voice before one joins.** Burrow tells that only to those in the voice, so each seat tells the host (`RoomNotice.talks`) and the host everyone (`RoomNotice.talkers`). A Potoo that doesn't know these notices ignores them. A notice that couldn't be sent goes out again every 2 seconds, as things stand then. The host can silence a seat for everyone while in the voice too, since only there one knows who is silenced.
- **Potoo's own incoming bar is for calls the system doesn't ring for:** on a Mac, and on iPhone and iPad while Apple's permission or the system's call screen is missing. Two ringing screens at once would leave it open which one counts. While that bar can be seen, the notification of the same call makes its sound without a banner. A controller answers with it only once it has shown for a second. It lies at the top and covers nothing one needs.
- **Who talks is a ring around their picture** (`voiceMarks`), read from the sound itself ten times a second. Faces keep their order, so nothing jumps while people talk, and `CallCompany` is apart from `RunningCall` so a syllable doesn't wake what watches the call.
- **Over a running game a face shows only while that person talks**, in a window without touches that is gone 0.6 seconds later, because a second window above the game costs it the direct way to the screen. On a Mac the game is another app's window, and nothing lies over it.
- **On a Mac** the call sits in the toolbar with a popover, a menu bar item offers Mute and Hang Up while a game is in front, and a shared game has a window of its own that can go full screen.
- **A failed unmute says why**, as an alert, but never over a running game on iPhone and iPad: there it waits in the in-game menu.
- **On iPhone and iPad a shared game's picture and sound come from the engine** (`EngineSession.share`), never the screen, so nothing else can be in them: VideoToolbox HEVC, H.264 where that is missing.
- **On a Mac they come from the game's window** through ScreenCaptureKit (`GameCapture`), the same for every engine, because the games run in processes of their own. Potoo picks the window itself, so nobody can share the wrong one by mistake, at the price of macOS's permission to record the screen, which it asks for at the first share. A window's title bar is in the picture. "Stop sharing" in the menu bar ends the share, and when the game replaces its window Potoo looks for the new one once.
- **Sound that reaches Potoo after it was played moves the mix back**, by as much as it is late and at most 0.2 seconds, or a Mac's captured sound would come too late to be sent. It moves forward again within 20 seconds once nothing is that late.
- **The engine draws for others only while someone watches**, and size and frame rate follow the bitrate Burrow asks for (`PicturePace`), so a share nobody looks at costs neither heat nor battery. Whether the game can be shown at all is asked before the others read of it (`EngineSession.checkSharing`), without a capture.
- **Every whole picture carries its codec and parameter sets**, so a viewer can begin at any of them, and the system's video layer decodes, which needs no decoder of ours.
- **A watched game's sound plays in the call's own audio engine**, so it follows the call's route and stops with it.
- **Guest input** is the whole pad state with the last few, as datagrams, only into a pad the player gave that guest. After 150 ms of silence everything is released. The engine puts each guest on a player of their own beside the controllers of the sharing device (`EngineCommand.guest`); in a one-player game they press for player 1. A game that answers slowly is told only what a guest holds now, never what they held meanwhile. Taking the pad back counts on the sharing device at once: whatever the guest's device still sends is dropped there. A guest leaves the game with the buttons that open the in-game menu, held for half a second, because all others go to the game. Engines take guests where Potoo builds them and the game runs inside Potoo.

## Trying it out

Settings › Calls measures what can only be measured on people's own devices. The results stay on the device until the player shares them: numbers, the app and system version and the kind of device, never who they are or whom they tested with.

- **The sound test uses the call's own sound** (`LiveVoice.testSound`, `DeviceSound`), with music of its own through an audio unit beside it, as a game has. It says how much of that music the microphone took, how much of a watched game's, and how much without Apple's processing to compare with. A call that begins ends the test first, so the two never set up the audio session at once.
- **The connection test sends packets like a voice's to another device, which returns them** (`ConnectionTest`), over a channel of its own, so nobody is rung and no server of ours takes part. The person's own devices answer at once, a friend's asks first and says no by itself during a game. Each network the device is on meanwhile gets its own numbers.

## Checked on real devices before it is promised

| What | Before |
|---|---|
| Game sound and echo with the microphone open: speaker, then Bluetooth headphones | unmuting ships |
| Talking over the speaker, hanging up, then listening and talking in a second call; and from one call straight into another, muted | unmuting ships |
| On a Mac, unmuting with Bluetooth headphones: the game keeps its full sound and the Mac's own microphone is used; headphones put on and taken off during the call | unmuting ships |
| A call from Wi-Fi to mobile and back, on mobile, and through a relay only | calls ship |
| Answering from the background with sound both ways | calls ship |
| Answering and declining with Potoo closed and the phone locked; nothing in the system log about a push without a call | calls ship |
| App and extension reporting one call with the same id: one ringing screen, no penalty for the second report | calls ship |
| Joining, muting and hanging up in Potoo while the system's screen shows the call (`ConversationManager.perform`) | calls ship |
| Going from one running call straight to another: the second has sound | calls ship |
| Voice in a room beside its game, on the phone: listening, unmuting, leaving the voice while the game plays on; an alarm or another call in between | room voice ships |
| Tapping Answer or Decline the moment the call appears on the locked phone | calls ship |
| Declining on the locked phone: the Mac stops ringing at once | calls ship |
| Taking a call on the Mac: the phone stops ringing and shows no missed call | calls ship |
| Name, picture and ringtone of the notification without Apple's permission | calls ship |
| Sharing from a Mac: asking for the permission, windowed and full screen, going between them, a minimized window, "Stop sharing" in the menu bar | game sharing ships |
| 20 minutes of a heavy game while encoding 1080p60: frame rate, heat, battery | game sharing ships |
