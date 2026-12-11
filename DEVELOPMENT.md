# Real-device microphone testing

Stop **Device Hub → More → Stop Screen Sharing** before recording on a physical
iPhone. Keep Xcode attached for console logs, and operate Record/Listen directly
on the phone. Do not click View Screen during a microphone test.

Apple documents that physical-device interaction in Device Hub prevents apps
from using the camera or microphone and can produce silent recordings:
https://developer.apple.com/documentation/xcode/interacting-with-your-app-in-device-hub

Verification:

1. Hold Record, speak for 4–5 seconds, release, and listen to the new slot.
2. Repeat after Listen and after Re-record; verify audio, trim boundaries, and
   playhead focus. Save and reopen the template to verify persistence.
3. Check Debug console `VoiceCapture PCM` logs. A nonempty file or advancing
   duration alone is insufficient: the recording must contain actual signal.

Capture owns its audio session. Start, stop, and audio-session restoration run
on the same serial queue; saving waits for capture shutdown. This prevents a
previous take from restoring the session while the next take starts.

On 2026-12-08, microphone loopback tests with screen sharing disabled produced
three nonzero recordings. PCM peaks matched file readback in all three takes
(approximately 0.91266, 0.91260, 0.91254). The same test with screen sharing
enabled produced only zero samples. The temporary tone and automatic test
launch code were removed after verification.

# Export albums

Single and bulk export share `ExportAlbumSettingsSheet`. Dates default to today
in the device time zone; names use the Gregorian format `OUT-yy-MM-dd`.
Daily mode reuses an accessible album with that exact name (or creates it if
missing). New-album mode always creates a separate album, even if the name
already exists. Duplicate titles in daily mode resolve by stable local identifier.

Bulk quota applies only to the current project's export batch, independently
of existing album contents. Output order and numbering remain unchanged.
For example, 12 outputs at 5 per album produce 5/5/2 on successive dates.
The start date/time zone are frozen when the export is confirmed, so crossing
midnight during a long export does not change the schedule. Albums are created
only when their first video saves; exports remain sequential.

Calendar/quota regression checks:

```sh
swiftc -parse-as-library ClipStencil/Domain/ExportAlbumPlan.swift Tests/ExportAlbumPlanTests.swift -o /tmp/ExportAlbumPlanTests
/tmp/ExportAlbumPlanTests
```
