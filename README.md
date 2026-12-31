<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/cover.webp">
  <img src="docs/images/temple-threads.webp" width="100%" alt="Temple Threads for macOS. Five Codex side chats are grouped under Checkout redesign and Search performance. The running count drops from three to one as work finishes.">
</picture>

<p align="center">
  <strong>Close the side chat. Get a notification when Codex finishes. Click to jump back in.</strong>
</p>

<p align="center">
  <a href="#install">Install</a> &nbsp; · &nbsp;
  <a href="#auto-watch">Auto Watch</a> &nbsp; · &nbsp;
  <a href="#find-a-side-chat">Find a side chat</a> &nbsp; · &nbsp;
  <a href="#appearance">Appearance</a> &nbsp; · &nbsp;
  <a href="#dashboard">Dashboard</a> &nbsp; · &nbsp;
  <a href="#privacy">Privacy</a> &nbsp; · &nbsp;
  <a href="README.zh-CN.md">简体中文</a>
</p>

You have Codex fixing a checkout bug, testing Apple Pay, and profiling a slow query. You close the side chats to focus. Ten minutes later, you're opening them one by one to see which results are ready.

**Temple Threads** puts that answer in your Mac’s menu bar. `3/5` means three of your five watched chats are running. Open the menu to see their timers, grouped by main thread. When a turn ends, the notification takes you straight to the conversation that needs you.

## Install

You'll need **macOS 15 or later**, Codex desktop with local side chats, and Apple’s Xcode Command Line Tools. If you need the tools, run `xcode-select --install` first.

```sh
git clone https://github.com/nateEc/temple-threads.git
cd temple-threads
make install
```

The installer builds the app on your Mac, puts it in `~/Applications`, and starts the menu bar app and local dashboard at login. It runs under your account without `sudo`.

1. Create a new main thread in Codex and start a side chat. It appears in the menu bar automatically.
2. To include older chats, choose **Add side chats…** in the menu, check the ones you want, and click **Save changes**.
3. If you want macOS alerts, allow notifications and use **Test alert** to try the round trip back to Codex.

Your watch list starts empty. Adding an existing chat won’t trigger alerts for past results. The installer verifies that both processes are running and that the dashboard on port 8764 belongs to this installation. If startup fails during an upgrade, it restores the previous installation.

## Keep the menu open

Click the **pin** next to the running count to keep the menu visible while you work in another app or open a thread. A filled pin means it’s on. Click it again to bring back automatic dismissal when you click outside.

While pinned, drag the title to move the panel or drag an edge or corner to resize it. A shorter panel scrolls the chat list while keeping the controls in reach. Temple Threads remembers the size and position. **Double-click the title** to restore automatic sizing below the menu bar.

Use **×** or the menu bar icon to hide the panel without stopping monitoring. **Esc** also works when the panel has keyboard focus. Temple Threads remembers your pin setting across restarts.

## Nested side chats

**A side chat can have side chats of its own.** In v1.4 the menu, picker and dashboard keep the whole branch under its original main thread.

<p align="center"><img src="docs/images/nested-chats.png" width="465" alt="The Temple Threads menu with Checkout redesign and Search performance as group headings. Branch lines connect each task to its parent. Test Apple Pay is folded with two chats and an unread result."></p>

Main threads have the largest headings. Follow the lines from each side chat to its parent, even when several branches are open.

Click an arrow to fold a branch. Its running count and unread dot stay visible. Each view remembers its own folds. In the menu and dashboard, click a title to open that exact thread. Hover for the full path.

Each watched chat contributes once to the total, with its own timer, completion and link. You can watch a deeply nested chat without watching its parents. Those parents still show the path but add nothing to the count.

## Auto Watch

**Auto Watch starts with the first side chat.** New main threads default to **New**. The app picks up side chats at every depth, including ones created while the app was closed.

In **Add side chats…**, **Auto-watch new main threads** is on by default. Turning it off keeps existing groups as they are. Turning it back on applies only to main threads you create after saving. Use the **Auto Watch** column for individual groups, then click **Save changes**.

| Mode | What gets watched |
| --- | --- |
| Manual | Only the side chats you check. |
| **New side chats** (default) | Your picks and every descendant created after the rule took effect. |
| All side chats | Existing and future descendants, even if a search hides some rows. |
| Inherit (branches) | Use the nearest ancestor’s rule again. |

The rule beside a side chat controls its descendants. The checkbox controls the chat itself. A branch with its own rule keeps it when the main thread’s rule changes. For example, set a busy branch to **Manual** and leave the rest of the project on **New**.

**Upgrading to v1.4?** Your rules, start dates and individual exclusions stay in place. Eligible nested chats join automatically without sending notifications for past results. Older groups you’ve never selected stay manual. Picking your first chat in one of those groups turns on **New** by default.

Uncheck a chat to exclude it. Switch a group to **Manual** to stop automatic additions and keep your picks. The app checks for new chats and title changes every three seconds. Reviving an older conversation won’t add it.

## Unread results

<p align="center"><img src="docs/images/unread.png" width="429" alt="A red dot on the menu bar icon and beside Review discount stacking. One other chat is still running. System notifications are off."></p>

**Keep notifications off and still see what finished.** A red dot appears on the menu bar icon and next to each side chat with a new result. A folded branch shows a dot for unread descendants. The dashboard mirrors these dots while the menu app is running. Opening a dashboard link leaves the dot in place.

Opening the menu leaves the dots in place. Open a side chat from the menu or a notification to clear its dot. Already saw the result in Codex? Click its red dot in the menu or picker, or right-click the menu row and choose **Mark as read**.

Unread dots survive restarts. Turning notifications back on won’t replay alerts for results the app already recorded while muted.

## Find a side chat

![The picker shows each main thread’s Auto Watch mode and each side chat’s creation date and last activity](docs/images/side-chats.png)

**Already closed the chat?** If Codex still has it in local history, you can find it here. Search by title, creation date, ID, or a pasted `codex://threads/…` link. Results keep their path back to the main thread, including descendants of matching branches.

**Two chats with the same name?** Compare the creation date with the last activity column. Hover for the full timestamps and thread ID.

| In the picker | Shortcut |
| --- | --- |
| Focus search | ⌘ F |
| Switch between All threads and Selected | ⌘ 1 / ⌘ 2 |
| Clear a search | Esc |
| Save the watch list | ⌘ S |
| Open Appearance | ⌘ , |
| Close without saving | ⌘ W |

## Appearance

**Press ⌘+ or ⌘− to resize text, and ⌘0 to restore your original sizes.** ⌘= also zooms in. Focus the menu panel, side chat picker or Appearance window first. A pinned panel in the background leaves shortcuts to the app you’re using.

**Appearance → Text zoom** shows the current percentage. Use the buttons to zoom from 80% to 130% in 10% steps, or click the percentage to reset. Text and timers scale together, and the dashboard follows on its next refresh. Zoom survives restarts and works with **Follow Codex** without changing your base font sizes or writing to Codex.

Choose **Appearance…** from the menu bar and turn on **Follow Codex** to bring your desktop colors and fonts to the menu, side chat picker, and dashboard. Turn it off to return to your own choices.

![Catppuccin in light mode with Avenir Next for the interface and Menlo for timers, shown in the live menu preview](docs/images/appearance.png)

- **Pick a theme for each time of day.** Choose from 29 Codex theme families (28 dark and 16 light palettes) plus the original Temple Threads green. Pick a favorite in each mode, then select **System** to switch with macOS.
- **Try a font before you commit.** Search the fonts on your Mac and see a live preview. Adjust **UI font** (11–16 px) for labels and titles and **Code font** (8–24 px) for timers, activity dates, and the dashboard count. Missing fonts fall back locally. No fonts are downloaded.
- **Changes save automatically.** The dashboard updates on its next check. **Reset to defaults** restores the original green and default fonts without changing your watch list.

## Dashboard

![Local Codex session dashboard showing three running side chats across two main threads](docs/images/dashboard.png)

Choose **Dashboard** or open [127.0.0.1:8764](http://127.0.0.1:8764/) on the same Mac. Leave it on a second display and click any title to open that thread in Codex. You can close the browser and still get notifications.

The app checks every three seconds. It remembers the latest finished turn ID in each watched chat, so it can catch a short turn even if it starts and finishes between checks. If several turns finish in one interval, only the latest is reported. A turn can complete, fail, or be interrupted.

*All screenshots and the animation use sample conversations rendered by the app.*

## Privacy

- **Read-only access to Codex.** The picker and Auto Watch read names, relationships, and dates from `~/.codex/state_5.sqlite`. The dashboard uses each watched thread’s current rollout filename from the same database to find its turn metadata in `~/.codex/thread_history_1.sqlite`. This keeps status and alerts tied to the latest run even when Codex changes how it stores the history. The app keeps the original conversation link and never opens the rollout files.
- **Optional appearance sync.** Only **Follow Codex** reads appearance settings from `~/.codex/config.toml`. The app writes the active mode, three colors, font names, and sizes to `appearance.json` next to the watch list. The dashboard serves just those appearance fields alongside chat status.
- **Stored locally.** The watch list and rules live in `~/Library/Application Support/Temple Threads/tracked.json`. The previous copy is saved as `tracked.previous.json`. macOS preferences hold your appearance choices, unread state, and last seen turn IDs. No analytics, account setup, or API key.
- **Tree and unread state.** The watch list stores the IDs and titles of ancestors for navigation. The app mirrors unread IDs in `unread.json` beside the watch list. The browser remembers collapsed IDs in local storage.
- **Visible locally.** The dashboard listens only on `127.0.0.1:8764`. Other software on the same Mac can read its status endpoint. Chat titles and ancestor paths can include prompt text and may appear in notifications. Hide notification previews before screen sharing.

## Maintenance

| Task | From the repository |
| --- | --- |
| Update and keep your watch list | `git pull --ff-only && make install` |
| Build the app without installing | `make build` |
| Run the tests | `make test` |
| Remove the app and both login agents | `make uninstall` |

Uninstall keeps your watch list and preferences. **Quit** exits the menu bar app until you reopen it or sign in again. The dashboard has its own login agent.

<details>
<summary><strong>Troubleshooting</strong></summary>

- **Reconnecting** — Check the reason and last successful check in the menu, then choose **Retry**. If the dashboard won’t start, check port 8764 and rerun `make install` in your Mac login session.
- **Unreadable watch list** — Choose **Restore…** in the menu when a backup is available. The app keeps a copy of the damaged file alongside it.
- **Missing chats or stale status** — Only locally recorded side chats are supported. An unexpected Codex exit can leave the last turn marked as running. Codex can also change its internal database schema between versions.
- **No notification** — Check System Settings → Notifications → Temple Threads and Focus settings. Run **Test alert** with at least one chat selected.
- **A link won’t open** — Make sure the Codex desktop app is installed and handles `codex://` links.

</details>

## Contributing

[Report a bug](https://github.com/nateEc/temple-threads/issues/new) with your macOS and Codex versions and the steps to reproduce it. Please remove private titles and IDs from screenshots. Keep session databases and watch lists off GitHub.

[MIT](LICENSE) · Independent community project. Unaffiliated with OpenAI.
