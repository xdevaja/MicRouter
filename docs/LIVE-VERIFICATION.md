# Native routing verification

## Scope and recommendation

New setups default to both native inputs. Saved routes change only by explicit selection.
MicRouterAudio 1.0.0 (100) was installed on macOS 27.3 arm64 via the packaged
driver and the same administrator operation used by Settings. A local test
launcher called the installer directly. Core Audio restarted and enumerated
MicRouter 1 and MicRouter 2 alongside another virtual microphone, BlackHole and the
existing Loopback device. The default input and output were unchanged.
The user reported cancelling the first repair in Settings. The subsequent UI attempt did not produce a detectable restart. The verified operations below used the installer directly.

The initial synthetic tests used the debug engine with simulated keyboard snapshots, a 48 kHz
synthetic source and live Core Audio readers. No physical mic, global keyboard
events, calls, cloud services or changes to saved profiles were involved.
See [setup and test commands](TESTING.md).

## Results

The final native run passed 147 checks across four tests.

| Check | Observed result |
| --- | --- |
| Shortcut states | Left sent tone to 1, right to 2. Both and neither produced zeros on both. The inactive windows were exactly zero. |
| Recovery | Stale loud samples were excluded on activation. Simulated input failure, recovery, disabled routing, uncertain keyboard state and the final state after rapid switching passed. |
| Steady signal | Each route carried a 1.2-second tone with no measured underruns in the final default-size run. The other route stayed at zero. |
| Abrupt producer exit | Two readers on 1 saw 12 ms of queued tone in the final run. The inactive route had no tail. All three readers continued receiving zeros, and a subsequent session could acquire both writers. |
| Contention | Before the fix, another process opened an active writer. The engine now reserves only the two hidden writers with Core Audio exclusive access. A second engine and independent AUHAL units were refused. When writer 2 was already occupied, startup released writer 1 and failed closed. |
| Rebuild | Four consecutive outputs-only starts stayed silent. Both reservations were released on stop. |

The driver sees Core Audio's mixed output. Single-client checks in the plug-in
alone did not prevent multiple applications from opening a writer. The app now
checks for existing activity and uses [Core Audio exclusive access](https://developer.apple.com/documentation/coreaudio/audiohardwaredevice).
This does not restrict who can listen to an input or who can open an idle writer.

## Timing

The final steady test at the original 192-frame I/O size measured the following
offsets in received audio frames divided by 48,000. They include callback
alignment and queued audio. They do not measure wall-clock speech latency,
physical key latency or network delays.

| Input | Simulated press to signal | Release to silence |
| --- | ---: | ---: |
| MicRouter 1 | 18.17 ms | 10.17 ms |
| MicRouter 2 | 19.92 ms | 7.92 ms |

The buffer sweep changed only the four virtual endpoints and restored all to
192 frames. In the final sweep, 128 and 192 passed. An earlier 128-frame run
had a 447-frame gap (9.31 ms) and a separate run reported one underrun.
Keep the system's 192-frame choice on this Mac. Do not force 128.
Requests for 256, 512 and 1,024 were skipped because the actual running
sizes stayed at 192. The driver's advertised 1,024-frame input latency was
unchanged. Comparing multiple driver latency builds under load remains open.

## Packaged app and maintenance

- With the packaged verification app running, repair replaced the driver,
  uninstall removed both visible inputs and hidden writer UIDs, and reinstall
  restored them. Each operation produced a new Core Audio process. The same
  app process reacquired both running writers at 192 frames after repair and
  reinstall. The installed bundle matched the packaged copy and passed strict
  signature verification. Noir Voix and External Headphones stayed selected.
  Other HAL driver directories retained their identities and modification times.
- An early verification build wrote temporary profiles over the saved profile.
  The user chose to discard that profile. The temporary store now handles both
  save and reset in memory. Regression tests cover populated and empty stores.
  The settings key remained absent during the repeated maintenance checks.
- A separate virtual microphone’s test session kept its writer active during a synthetic
  MicRouter run. Both routing and steady signal passed (102 checks, no measured
  underruns). This exercised concurrent writers using a synthetic source.
- The selected Noir Voix advertises 48, 96 and 192 kHz. It remained at 48 kHz.

## Local speech attempt

Physical input capture passed nine checks. The user reported that routing
worked. During the timed attempt the observer counted eight Option transitions
and 1,132 silent windows after the final release. It detected no unexpected
signal, but did not confirm sustained signal on either active route or a
both-held window. The full sequence was incomplete. The observer now reports
sampled windows separately from successful windows to help diagnose retries.

## Manual follow-up

**Roblox and Discord together passed manual testing.** The user confirmed
both apps worked simultaneously with the native MicRouter inputs selected.
Loopback and BlackHole were installed on this Mac. The project owner waived the clean-Mac installation
check for milestone 6. It was not run. App versions and fullscreen state were not recorded.

## Optional live checks

The project owner accepted milestone 5 based on the results above. The following
scenarios remain unverified and are optional follow-up work.

1. Verify the packaged app with physical speech and Option keys using the
   [local speech check](TESTING.md#local-speech-check). Include non-48 kHz capture.
2. Check loss and return of the selected mic, screen lock and sleep/wake.
   Verify silence until trusted key state returns.
3. Check fullscreen Roblox and each app individually in private sessions.
   Record versions and verify silence on the inactive route for each shortcut.
