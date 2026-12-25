# Test and verify

For first-launch testing, use a fresh macOS account and the standard build.
Check that both native inputs are selected before installing the driver.
Do not delete existing preferences to simulate an upgrade.

```sh
./Scripts/test.sh                              # core + available hardware tests
MICROUTER_RUN_AUDIO_TESTS=0 ./Scripts/test.sh  # core tests only
./Scripts/test.sh --filter HardwareTests       # run matching tests only
```

For **native-only live tests**, quit MicRouter, close calls and voice apps,
and leave the native driver installed. Any app listening to a test input can
hear the tone. Run from the repository root.

```sh
swift run MicRouterTests --native-live
swift run MicRouterTests --native-buffer-sweep
```

The first command targets only the two MicRouter UIDs. It generates a tone in
memory, simulates shortcuts inside the engine, opens both native inputs and
tests both routing modes, Mute All, simultaneous readers, contention, abrupt producer exit, silence and graph restarts. Neither
command opens the physical mic or sends system keystrokes. The second temporarily
changes the four idle native endpoints' I/O buffer sizes and restores them on
normal exit. Let it finish. A requested size that Core Audio does not apply is
reported as skipped. The driver’s reported latency is a separate setting.

If the app cannot reserve a writer, quit any other instance that might be
feeding the virtual microphones, then refresh devices. Multiple apps can still
listen to a public microphone.

### Local speech check

Quit any running MicRouter instance and close calls and voice apps. Verify that
the macOS default input is the physical mic you intend to test. The temporary
session uses that mic and both native routes. Apps listening to those inputs
can hear you. Changes to groups in this session are discarded when you quit.
Driver operations still affect the system.

```sh
./Scripts/build-app.sh
open -n "$PWD/build/MicRouter.app" --args --verify-native
```

Allow microphone and Input Monitoring access for MicRouter. Once routing is
ready, run `swift run MicRouterTests --native-observe` in Terminal. Allow access
for the test process if prompted. Within 90 seconds, speak for three seconds
each while holding left Option, right Option, then both. Release between
holds. Alternate six quick taps, then release both and wait for the result.
Quit the temporary MicRouter instance when finished.

The observer reads both virtual inputs and polls Option flags. It reports
counts without saving audio. A pass requires ten fresh windows per state,
silence on every sampled inactive input, at least ten Option transitions and
silence after release. The first 150 ms after each change are excluded.
This checks steady routing. It cannot identify speech, measure switch latency
or confirm what a voice service received.

The general hardware suite exercises:

- global listen-only event tap distinguishing Left Option, Right Option, both,
  and neither;
- physical microphone capture through Core Audio;
- fail-closed behavior when devices are missing;
- an end-to-end test that requires two virtual loopback devices: independent
  streams, silence on the inactive output, release latency, both-key silence,
  rapid switching, stale-buffer rejection, input error/recovery, explicit
  disable/enable, and uncertain keyboard states. If fewer than two virtual
  loopback devices are present, this test is explicitly reported as
  `SKIP`, not passed.

**Manual compatibility check.** Roblox and Discord worked simultaneously
using the native MicRouter microphones on a Mac with Loopback and BlackHole
installed. Installation without third-party routing software has not been tested.
