# MicRouter setup guide

MicRouter captures one physical microphone and routes it to virtual inputs.
**Push to Talk** is the default. **Push to Mute** can transmit to several
groups at once after you explicitly confirm **Go Live**. Each group shares
one signal with every app listening to that virtual microphone.

## 1. Requirements

- macOS 15 or later (built and tested on macOS 27.2.1 arm64).
- A physical microphone.
- **One virtual microphone per enabled group.** A single group works with
  one virtual microphone. The bundled driver provides **MicRouter 1** and
  **MicRouter 2** for the default Roblox and Discord groups. Saved device
  choices and unassigned slots stay unchanged.

## 2. Open MicRouter

Open **MicRouter.app**. The app lives in the menu bar.

Clicking the split symbol in the menu bar shows a compact menu with the
current status, **Mute All** or the action to resume, **Settings… (⌘,)**, **Refresh Devices**, and
**Quit**. Choosing **Settings…** opens the separate MicRouter Settings window
with a native sidebar listing General, Groups, and Setup. General shows a
compact routing status and the main routing action, followed by **Microphone**,
**Routing** and **Preferences**. Shortcut feedback appears for an active shortcut,
a held mute or a keyboard issue. The sidebar footer shows the current status and
**Local only · no audio recorded**. Closing that window leaves MicRouter
running in the menu bar. When setup needs attention, the window opens directly
to **Setup**.

The white fork on graphite identifies the app in Finder. The
menu bar uses a monochrome version that adapts to light and dark mode.

- **Ready** — Both upper circles are open.
- **Live** — The left circle fills for MicRouter 1 and the right fills for
  MicRouter 2, even if you recreate a group or change its shortcut.
  Other virtual microphones use a solid fork. A bar joining the filled
  circles means multiple groups are live. Hover for the full list.
- **Muted** — A diagonal slash crosses the fork. Hover or open the menu for the reason.
- **Off** — The power symbol means routing is disabled.

Under **Settings → General → Preferences**, turn on **Show group icon in menu bar**
to show up to two live icons and a count for additional groups. Turn it off for the fixed-width Minimal
view. New setups start in Minimal mode. Upgrades keep the previous badge
until you change it. Click the information button in **Preferences** to preview
the symbols and group labels. This choice saves immediately and does not change routing.

## 3. Choose virtual microphones

Each enabled group needs a different virtual microphone. Existing device
assignments are preserved. A new setup reserves both native
inputs before installation. If any enabled input is unavailable, routing
stays silent until the driver is ready or you explicitly select other devices.

### Share a group across apps

Open **Settings → Groups**. Each row shows the group’s icon, name,
virtual mic, shortcut keycap and a textual live, muted or disabled status.
Use the switch to enable or disable the group. Click the row to open its editor,
view the output meter or change the name, icon, shortcut, virtual mic or app
checklist. Group changes save immediately. The app checklist has its own
**Save** button. Click **Done** to close the group editor. Installed app artwork
appears when available. The saved icon remains the fallback.

1. Click **Choose Apps…** and search by app name or bundle ID. Use
   **Other App…** for apps outside the standard Applications folders.
2. Check as many apps as you like. **Selected** filters the list.
   **Running** means the app was open at the last refresh. MicRouter cannot
   confirm which microphone it uses. Refresh to update the snapshot.
3. Click **Save** to keep the checklist or **Cancel** to discard changes.
   **Edit Apps…** lets you remove an app by unchecking it, even if it is
   no longer installed. The checklist starts empty on upgrade.
4. In each app’s own audio settings, choose the group’s virtual microphone.
   Checking or unchecking an app never changes where audio goes.

For example, select **MicRouter 1** in both Roblox and OBS, and
**MicRouter 2** in Discord. In Push to Talk with default shortcuts, Left Option sends
your voice to Roblox and OBS together. Right Option sends it to Discord.
Release both keys or hold both to mute both groups.

Every app using that input can hear the group. The name and icon are labels.
Choose inputs in each app’s audio settings. Create a separate group only
when you need a separate shortcut and have another virtual mic available.
Existing profiles appear as groups with their saved settings.

### Install MicRouter Audio

1. Open the packaged app and go to **Settings → Setup →
   MicRouter Audio**. Check the bundled version. A development executable
   launched with `swift run` does not include the driver. Setup shows
   permissions (hidden while routing is idle) and MicRouter Audio. An attention
   card appears only when there are setup issues or a driver check or change is
   in progress, with the current issues and their fixes. Working legacy routes
   using other available virtual microphones do not require a native
   installation.
2. Finish calls and recordings. When the driver is absent, select
   **Install Driver…** and review the confirmation. Cancel leaves your setup
   unchanged. If you continue, MicRouter pauses routing and macOS requests
   administrator approval. Driver controls are unavailable while checking,
   when the driver folder cannot be verified, or while another driver change
   is in progress. A missing or invalid bundled driver disables Install and
   Repair.
3. The app installs the local bundle at
   `/Library/Audio/Plug-Ins/HAL/MicRouterAudio.driver` for all users. It
   restarts Core Audio, interrupting sound in every app. No driver download
   is needed. This local build is ad-hoc signed.
4. Wait for both microphones to appear. Use **Refresh** in **MicRouter Audio**
   if needed. The version and signature check covers the driver files on disk,
   and the status confirms whether **MicRouter 1** and **MicRouter 2** are
   available to Core Audio. Neither check confirms that a call app receives
   sound.
5. If the installed driver is healthy, **Repair Driver…** and **Uninstall…**
   stay under **Advanced**. An incomplete, invalid or missing
   **MicRouter 1**/**MicRouter 2** pair surfaces repair guidance and
   **Repair Driver…** automatically; destructive **Uninstall…** remains
   under **Advanced**.
6. For a new setup, select **MicRouter 1** in Roblox and **MicRouter 2** in
   Discord. Leave the macOS system input and output unchanged. The hidden
   writers need no manual setup. For an upgrade, follow the steps below.

### Switch existing groups and roll back

1. End calls and select **Mute All** before releasing the shortcuts. Keep the old
   virtual devices installed. Note each app's current input before changing it.
2. Under **Setup → MicRouter Audio**, click **Use MicRouter
   Inputs…**. Check the proposed assignments before confirming. The original
   Roblox group gets **MicRouter 1** and Discord gets **MicRouter 2**, even
   if renamed or reordered. Other groups keep their devices. If the groups
   are already mapped, skip this step. Both original groups must exist and
   neither microphone can be assigned to another group.
3. In Roblox's input selector choose **MicRouter 1**. In Discord's voice
   settings choose **MicRouter 2** as the input device. Leave the macOS input
   and output unchanged. Re-enable routing and test privately before a call.
4. To undo the switch, disable routing, click **Restore Previous Inputs…** and
   confirm. Set both apps back to their previous inputs before re-enabling
   routing. The saved pair survives relaunch. Reconnect missing devices or
   free them from other groups first. Previously empty slots return to empty.
   Manually changing either built-in assignment or deleting either group
   clears this restore option. For manual changes, use **Groups** to select
   each previous device. Remove the native driver only after testing rollback.

### Driver maintenance

When the installed driver is healthy, **Repair Driver…** and **Uninstall…**
live under **Advanced**. **Repair Driver…** replaces the installed
MicRouter driver with the bundled version. **Uninstall…** removes only this
driver and stays under **Advanced**; an invalid driver or missing microphone
pair offers **Repair Driver…** automatically. Both actions require the same
confirmation, administrator approval and audio restart. Saved group choices
remain intact. If an enabled group loses its device, routing stays silent
until you restore the device or choose another available microphone. To
switch back, select your previous inputs in Groups and in each target app.

If the folder cannot be identified as MicRouter's driver, the app leaves it
untouched. If the audio restart fails after the files change, restart the Mac
and refresh devices before testing.

## 4. Grant permissions (with explanations)

When a group is enabled, MicRouter uses two permissions.

- **Microphone** — needed to capture the selected physical microphone for
  routing. Samples stay in a small in-memory ring buffer and are never recorded,
  written to disk, or uploaded. No audio is captured while MicRouter is not
  running.
- **Input Monitoring (listen-only event tap)** — needed to detect Left/Right
  Option and custom shortcuts while other apps, including fullscreen games, are
  focused. The event tap is listen-only: MicRouter never consumes or modifies
  key events. Shortcut matching uses only modifier state and held virtual key
  codes; no text input is collected or stored.

If a permission is denied, MicRouter stays silent (fail-closed) and shows an
**Open Settings** button for the relevant System Settings → Privacy & Security
pane. After changing a permission, return to MicRouter or click **Refresh**
in **Setup → MicRouter Audio**. Permissions are rechecked about every
0.75 seconds. Device
notifications trigger a refresh. Healthy background routing also scans for
device changes about every five seconds.

Routing pauses when the Mac locks or sleeps. Push to Talk resumes after the
Mac and display wake and the session unlocks. Push to Mute requires a new
**Go Live** confirmation. Release held keys before talking again.
If the selected mic disconnects, reconnect the same mic. The app retries
transient audio failures after approximately 2, 4 and 8 seconds. If audio
stays silent, choose **Refresh Devices** and check the selected inputs.

## 5. Select the correct microphones in each app

Select **MicRouter 1** in Roblox and **MicRouter 2** in Discord for the
default groups. If you changed an assignment, use the virtual microphone
shown in **Groups**. Leave the system input, output and physical microphone
volume unchanged.

## 6. Use

Choose a mode in **Settings → General → Routing**. Switching modes mutes all
groups. **Mute All** is always available near the top of **General** and in
the menu bar. It silences virtual outputs. The physical mic can remain
active. Sound already queued in another app can still play briefly.

### Push to Talk (default)

Choose **Enable Push to Talk** if routing is off.

- **Left Option only** → Roblox virtual microphone receives voice; Discord
  virtual microphone receives exact digital silence.
- **Right Option only** → Discord virtual microphone receives voice; Roblox
  virtual microphone receives exact digital silence.
- **Both keys held** → no route; both receive silence.
- **Released / no shortcut** → both receive silence.
- Releasing a shortcut stops transmission on the very next output buffers.
- A shortcut can be changed on any group by opening its editor and clicking
  **Record**. Modifier-only shortcuts (such as Left Option), modifier chords,
  and one ordinary key with optional modifiers are accepted. Extra modifiers or
  extra keys never activate a shortcut. Duplicate active shortcuts make that
  shortcut silent. While recording, all routing is paused.

### Push to Mute (opt in)

1. Give each enabled group a unique shortcut. Check that every listening
   app should receive speech. The app checklist cannot restrict listeners.
2. Select **Push to Mute**, release all keys, click **Go Live…** and review
   the groups. Confirm **Go Live** only when ready to transmit immediately.
   **Cancel** keeps every group silent.
3. With default shortcuts, holding Left Option mutes Roblox and leaves
   Discord live. Right Option mutes Discord and leaves Roblox live. Both
   keys mute both groups. **Releasing both sends speech to both.** Other
   enabled groups stay live unless their own shortcuts are held.
4. Additional keys do not cancel a held mute. Use **Mute All** before
   leaving the Mac or changing audio settings. The mode is saved locally.
   Relaunch, shortcut edits, audio rebuilds, sleep, lock, loss of keyboard
   state or audio errors require fresh confirmation before transmitting.

### Fail-closed behavior

Routing is silent on startup until permissions/devices are ready and a trusted
keyboard state is observed, whenever routing is disabled, when the microphone
or a virtual device disconnects, if capture/output reports an error, if the
keyboard tap times out or loses permission, while the screen is locked or the
Mac is sleeping, and after wake until a clean keyboard state is confirmed. Both
virtual streams remain active and receive zeros while inactive. Activation
discards pre-activation buffered audio, so stale speech cannot leak into the
next transmission.

### Customize

- **Enable/disable a group**: switch on its row in Settings → Groups.
- **Group editor**: Click a row to edit the name, icon, shortcut,
  virtual mic and app checklist. Inline warnings appear only for conflicts
  among enabled groups: duplicate active shortcuts stay silent, and enabled
  groups need distinct, available virtual microphones. A disabled group with a
  duplicate assignment never blocks an enabled route. Missing assignments stay
  unselected or marked unavailable and are never replaced automatically. The
  app checklist is informational only; it never changes where audio goes or
  restricts other apps using the same virtual mic.
- **Add or remove groups** in Settings → Groups. To delete a group, open
  its editor, choose **Remove Group…** and confirm. You can delete the last
  group. With no enabled groups, MicRouter stops capture and shortcut
  monitoring. The list stays empty after relaunch. **Restore Default Groups**
  brings back Roblox and Discord with their native mics and Option keys.
- **Add Group** opens the editor for a new group. Choose its virtual mic explicitly.
  Additional groups start disabled when another group is enabled. Use the
  switch to enable them. One enabled group needs only one virtual mic.
  To move an assignment, choose **Not selected** on its current group first.
- **Name/icon**: open the group editor. The icon accepts one emoji or a few
  characters. The saved icon is used when installed app artwork is unavailable.
- **Microphone**: Settings → General → **Microphone** picker. If the
  selected device disappears, MicRouter keeps it unavailable and stays silent
  rather than silently switching mics.
- **Virtual microphone per group**: open the editor in Settings → Groups and
  pick a device. If a group's device is unavailable, routing stays silent with
  a warning.
- **Routing controls** are in the menu bar and at the top of **Settings → General**.
- **Launch at login**: switch in Settings → General → **Preferences**
  (`SMAppService.mainApp`). If macOS asks for approval, approve it in System
  Settings → General → Login Items.
- **Quit**: **Quit MicRouter** in the menu bar menu. Quitting stops capture and routing.
- All settings are saved locally in your user preferences.

## 7. Check your setup

Start with **Push to Talk** in a private session. Hold each assigned shortcut
and check the input meter in the intended app. Release it and confirm the
meter falls silent. If a group is silent unexpectedly, check its enable
switch, shortcut and virtual mic, then use **Setup → MicRouter Audio → Refresh**.

If Settings shows **Idle** or **General** shows **Routing is idle**, choose
**Manage Groups** (or open **Groups**) and add or enable a group. You can also
restore the default pair when the list is empty.

## 8. Privacy

- MicRouter does not save or upload audio. Apps listening to a virtual mic
  can transmit or record what they receive.
- Only in-memory audio buffers exist; no analytics/telemetry.
- Preferences are stored locally under `com.microuter.app.settings.v1` in
  UserDefaults. Group settings include names and bundle IDs of apps you
  select. The picker reads installed and running app metadata locally.
  It does not save the full catalog, paths, or running history.
- MicRouter does not modify other apps and does not capture
  system playback.
- The physical microphone's volume setting is never changed.
