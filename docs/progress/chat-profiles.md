# Conversation profiles

Make active group and friend profiles reachable from the chat header. Bring the title and the Friends tab bar along with navigation and keep the edge of Send smooth.

- Checked previous issues, PRs and the chat changes in #153, #164 and #165. The current title has a button only for a known person. Group details already exist in Burrow's directory. The title is hosted in the navigation bar and the compact chat alone requests a hidden tab bar. The iPhone recording shows the title popping in about 450 ms after the push starts and a soft left edge even when Send is at rest. A programmatic pop brought tabs back immediately. Check an actual back action as well.
- Added rename, mute and leave to FriendsModel. All 15 focused tests passed, including title, directory, mute and membership changes.
- At a window width of 1100 points, the Mac tabs moved 150.5 points right in Friends and 154 points left in Library. At 780, Moments and Library lost all four tabs to overflow. The split view centres tabs over the detail column and toolbar search takes 41% of the window. Moving both into the content and using a single selection for chats, requests and blocked people fixed the jump in #176. All 88 samples showed fixed positions at each width across scrolling, searching and switching. Command-F focused the right field six times. The 21 focused navigation and Friends tests passed. Recheck the right panes as the last offscreen images came back black.
- #177 shipped group details on both platforms. All 22 focused tests passed. The Mac run showed the header and a separately rendered profile with four members and the expected admin actions. Direct window capture omitted some composited layers. Check an actual tap.
- #178 merged the fixed Send button. Its circle scales around the centre and fades with Reduce Motion. The 11 focused tests and the iOS simulator and Mac builds passed. The animation still needs a visual check.

## Draft branch `ui/chat-avatar`

The conversation now keeps a stable container while messages load. On iOS the avatar and name are in a top safe area inset. Tapping a known person or an active group presents a sheet from the circular avatar, with the system default transition under Reduce Motion. The Message action dismisses the sheet before opening the chat. Mac keeps its existing presentation.

Swift parsing passed and 22 route, Friends and profile model tests passed. This draft has not been built on Apple platforms or run. Check the temporary 44-point negative inset for hit testing, long names, larger text, landscape and overlap with Back and Join. Check sheet dismissal from chat, room and root profiles. Record entry, profile zoom, native Back and interactive pop to verify the tab bar timing.
