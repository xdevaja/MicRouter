# Legacy virtual microphones

MicRouter Audio is the default. MicRouter still recognizes existing Loopback
and BlackHole devices. Version 1.6.0 removes the bundled BlackHole installer
and third-party setup links. It leaves installed drivers and saved UIDs alone.

## Checking an existing setup

1. Close voice sessions and choose **Mute All**. Note the physical input,
   virtual device names, group assignments and shortcuts.
2. For [Loopback](https://rogueamoeba.com/loopback/), use a separate virtual
   device for each independent group. Check that it accepts audio from
   MicRouter and has no other sources feeding speech around the mute gate.
   For [BlackHole](https://existential.audio/blackhole/), existing 2ch and
   16ch devices are separate choices. Two channels on a single device
   do not provide two independent group inputs.
3. Use **Settings → Setup → MicRouter Audio → Refresh**. Match each virtual mic in
   **Groups** with its input inside the receiving apps. Check one group
   at a time with Push to Talk in a private session.
4. Reopen MicRouter and verify that names, shortcuts, disabled groups and
   device choices persist. Disconnecting a selected device must never
   cause an automatic substitution.

## Migration and rollback

Follow [switch existing groups and roll back](SETUP.md#switch-existing-groups-and-roll-back).
Keep third-party devices installed during rollback testing. If the original
two group IDs are no longer present, assign devices manually. New custom
groups begin unassigned. MicRouter does not download or manage third-party
drivers. Consult the respective vendor for installation and removal.

See [test procedures](TESTING.md) for the separate hardware suite.
