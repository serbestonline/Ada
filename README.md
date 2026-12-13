<p align="center">
  <img src="assets/icon.png" width="150" alt="Ada icon">
</p>

<h1 align="center">Ada</h1>

<p align="center">
  <b>A small black island at the top of your Mac's screen that shows what Claude Code and Gemini Antigravity are doing.</b><br>
  Glance up to see the current step and how long the turn has been running. When a turn finishes, Ada chimes and your screen glows.
</p>

<p align="center">
  <img src="assets/work.gif" width="900" alt="Ada showing Claude thinking, reading, searching, editing and building">
</p>

---

When Claude Code or Gemini Antigravity works on something long, you switch to another window, another display or another task. Then you keep coming back to check whether it is done. Ada saves you the trip:

1. **See the current step from anywhere.** A black island sits at the top center of the screen, under the notch on a MacBook or over the menu bar on an external display. It shows the chat's name, the current step (*Reading*, *Editing · LoginView.swift*, *Running · Build the app*) and a timer for the turn.
2. **Know the moment it is done.** When the turn ends, the island turns green, a soft two-note chime plays and, after a long turn, every display glows three times.
3. **Keep track of several chats.** Hover over the island to see your other Claude and Gemini chats together. Click a row to jump back to it.

Ada is driven by [Claude Code hooks](https://docs.claude.com/en/docs/claude-code/hooks) and [Antigravity hooks](https://antigravity.google/docs/hooks), so it works across the Claude desktop app, the `claude` CLI, the Gemini desktop app and the `agy` CLI in one island. It runs in the background, has no Dock icon and sends nothing anywhere.

*Ada* means *island* in Turkish. The labels follow your system language: Turkish on a Turkish Mac, English everywhere else.

## Contents

- [What the island shows](#what-the-island-shows)
- [When Claude finishes](#when-claude-finishes)
- [Hover and click](#hover-and-click)
- [External displays and the notch](#external-displays-and-the-notch)
- [Hide it or move it anywhere](#hide-it-or-move-it-anywhere)
- [Installation](#installation)
- [How it works](#how-it-works)
- [Building and contributing](#building-and-contributing)

## What the island shows

On the left, a spinning asterisk (orange for Claude Code, blue for Gemini Antigravity), the chat's name and, in grey, the current step. On the right, the time since the turn started.

| The agent is… | The step reads |
|---|---|
| between tools, thinking | **Thinking** |
| reading a file | **Reading** · file name |
| editing or writing a file | **Editing** · file name |
| running a shell command | **Running** · the command's description |
| searching the code | **Searching** |
| fetching a page or searching the web | **Browsing the web** |
| running a subagent | **Running an agent** · its task |
| generating an image | **Generating image** |
| asking you a question | **Asking you** |
| waiting for you to approve a tool | **Waiting for your approval** |

The island always stays a single line. If several chats are working at once, it just says how many (*2 chats running*); when both Claude and Gemini chats are active at the same time, the orange and blue asterisks spin side by side. Hover over the island to see each of them. When nothing is running, it shows the chat that finished last.

## When Claude finishes

<p align="center">
  <img src="assets/done.gif" width="900" alt="The island turns into Done and the screen glows three times">
</p>

When a turn ends, the island shows the name of the chat that just finished with a green check and **Done**, even if other chats are still working. Right underneath, a preview band opens and streams the first sentence of the reply word by word, pauses for a few seconds so you can read it, and then folds back into a single line. It also plays a short two-note chime that is generated in code, so there is no sound file.

If the turn took longer than 20 seconds, every connected display also glows white three times. It is the same pulse the [Houra](https://github.com/serbestonline/Houra) focus timer uses when a break is due. Quick answers only chime, so a short back-and-forth does not flash your screen.

When no other chat is working, the island stays on **Done** with the length of the last turn until a new turn starts or you dismiss it.

## Hover and click

<p align="center">
  <img src="assets/hover.gif" width="900" alt="Hovering over the island lists the other chats; clicking one opens it">
</p>

Move the mouse onto the island and it slides open: first every chat that is still working, in the order their turns started, then the chats that finished in the last 12 hours, newest first. Each row shows the chat's name as it appears in the Claude app, what it is doing and its timer. Move the mouse away and the island closes again.

**Click a row** and that chat opens directly in the Claude desktop app or Gemini desktop app. Working chats can be clicked the same way. Chats started from the terminal have no window in the app, so clicking them just brings the app to the front. (For Gemini Antigravity, macOS will ask for Accessibility permission once so Ada can select the matching chat in Gemini's sidebar.)

**Dismiss finished chats.** Hover over any finished row (either on the single-line island or inside the hover list) and the timer turns into a small `×` button. Click `×` or right-click the row to remove that chat from the island immediately.

## External displays and the notch

<p align="center">
  <img src="assets/displays.png" width="900" alt="The island on an external display and on a MacBook with a notch">
</p>

The island follows your mouse to whichever display it is on. On an external display it sits over the middle of the menu bar. On a MacBook with a notch it grows down from the notch, so the text sits just below it. It stays visible on every Space and over full-screen apps.

## Hide it or move it anywhere

<p align="center">
  <img src="assets/capsule.png" width="600" alt="The island pulled away from the menu bar as a capsule, with its list opening down and up">
</p>

Ada has a small icon in the menu bar: a square with the island hanging from its top. Its menu has two things:

- **Hide island.** The island stops drawing until you show it again, and the icon dims so you remember it is hidden. The chime and the screen pulse still play when a long turn finishes.
- **Position.** *In the menu bar* is the island you know. *Free position* turns it into a capsule that stays wherever you put it.

You can also just **drag the island** off the top of the screen. It becomes a capsule with rounded corners and stays where you drop it; it no longer follows the mouse to other displays. While you drag, a dashed outline appears at the top centre of the screen. Drop the capsule there and it snaps back into the menu bar. Hovering still opens the list, and if the capsule sits near the bottom of the screen the list opens upwards instead. A short click still opens the chat; only a real drag moves it.

Ada remembers the position and whether it is hidden. If the display the capsule was on is unplugged, it goes back to the menu bar.

## Installation

Requirements: macOS 14 or later on Apple Silicon, the Xcode Command Line Tools and [Claude Code](https://docs.claude.com/en/docs/claude-code/overview) and/or [Gemini Antigravity](https://antigravity.google/docs). There is no Xcode project and no third-party dependency.

### 1. Build and install the app

```bash
xcode-select --install          # if the Command Line Tools are not installed yet

git clone https://github.com/serbestonline/Ada.git
cd Ada
./build.sh --install            # builds, installs to /Applications and starts Ada
```

| Command | Result |
|---|---|
| `./build.sh` | Builds `build/Ada.app` |
| `./build.sh --install` | Also installs it to `/Applications` and restarts it |

### 2. Connect it to Claude Code

Add Ada to the `hooks` section of `~/.claude/settings.json`. Every event runs the same command:

```json
{
  "hooks": {
    "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "/Applications/Ada.app/Contents/MacOS/Ada hook", "timeout": 5 }] }],
    "PreToolUse":       [{ "matcher": "*", "hooks": [{ "type": "command", "command": "/Applications/Ada.app/Contents/MacOS/Ada hook", "timeout": 5 }] }],
    "PostToolUse":      [{ "matcher": "*", "hooks": [{ "type": "command", "command": "/Applications/Ada.app/Contents/MacOS/Ada hook", "timeout": 5 }] }],
    "Notification":     [{ "matcher": "permission_prompt", "hooks": [{ "type": "command", "command": "/Applications/Ada.app/Contents/MacOS/Ada hook", "timeout": 5 }] }],
    "Stop":             [{ "hooks": [{ "type": "command", "command": "/Applications/Ada.app/Contents/MacOS/Ada hook", "timeout": 5 }] }],
    "SessionEnd":       [{ "hooks": [{ "type": "command", "command": "/Applications/Ada.app/Contents/MacOS/Ada hook", "timeout": 5 }] }]
  }
}
```

If you already have hooks for some of these events, add Ada's entry next to them in the same list. Running sessions pick up the change on their next step.

### 3. Connect it to Gemini Antigravity

Add an `ada` entry to `~/.gemini/config/hooks.json` (global across all workspaces, or `.agents/hooks.json` for a single project):

```json
{
  "ada": {
    "PreInvocation": [
      { "type": "command", "command": "/Applications/Ada.app/Contents/MacOS/Ada agy PreInvocation", "timeout": 5 }
    ],
    "PreToolUse": [
      { "matcher": "*", "hooks": [{ "type": "command", "command": "/Applications/Ada.app/Contents/MacOS/Ada agy PreToolUse", "timeout": 5 }] }
    ],
    "PostToolUse": [
      { "matcher": "*", "hooks": [{ "type": "command", "command": "/Applications/Ada.app/Contents/MacOS/Ada agy PostToolUse", "timeout": 5 }] }
    ],
    "Stop": [
      { "type": "command", "command": "/Applications/Ada.app/Contents/MacOS/Ada agy Stop", "timeout": 5 }
    ]
  }
}
```

You do not need to start Ada yourself or add it to your login items: if it is not running, the first hook starts it.

## How it works

- **One binary, two roles.** Claude Code runs `Ada hook` and Gemini Antigravity runs `Ada agy <Event>` for every lifecycle event, passing the event as JSON on stdin. That short-lived process turns it into a label (for example *Editing · main.swift*), sends it to the running island, prints the hook response JSON when required (`{"decision":"allow"}` for Antigravity `PreToolUse`, `{}` for other events) and exits. Without arguments, the same binary is the island itself.
- **Chat names and links.** For chats in the Claude desktop app, Ada reads the chat's title and id from `~/Library/Application Support/Claude/claude-code-sessions` and opens a chat through `claude://code/continue?session=…`. For Gemini Antigravity chats, Ada reads the conversation title read-only from `~/.gemini/antigravity*/conversation_summaries.db` (SQLite) and clicking brings `Gemini.app` to the front. If a title is unavailable, rows fall back to the workspace folder name.
- **Interrupted turns.** If you stop a Claude Code turn with Esc, it sends no *Stop* event, so after 10 minutes without any event the island returns to the last finished chat. In Antigravity, `USER_CANCELED` stops the row silently as *Stopped* without playing the chime or screen pulse.
- **Privacy.** Everything stays on your Mac. Ada keeps the chats in memory only; the only things it saves are the capsule's position and whether the island is hidden, in its own preferences.

## Building and contributing

The app is plain Swift (AppKit + SwiftUI + SQLite3) in `Sources/`:

| File | What it does |
|---|---|
| `main.swift` | Hook mode, the island's state and view, the window, the screen pulse and the chime |
| `Media.swift` | Draws the README's GIFs and images on a mock desktop |

| Command | What it does |
|---|---|
| `Ada selftest` | Checks the Claude Code and Antigravity hook labels |
| `Ada snapshot <file.png>` | Draws the island's states into one image |
| `Ada title <session-id>` | Prints the desktop app's title and id for a Claude Code or Antigravity session |

The GIFs and images in this README are produced by the app itself: `./scripts/make_media.sh` builds the app, draws each scenario frame by frame on a mock desktop and turns the frames into GIFs with [ffmpeg](https://ffmpeg.org). No screen recording is involved.

## Credits

- The screen pulse and the chime come from [Houra](https://github.com/serbestonline/Houra).
- Made by [Serbest](https://github.com/serbestonline).

## License

MIT
