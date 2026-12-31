# Aftervox for iPhone and iPad

Native SwiftUI source for iOS 17 and newer. The app uses AVAudioEngine, Apple Speech, Keychain and URLSession. Google, Discord and GitHub sign-in open the system authentication session. All app screens are native.

## Run on an iPhone

1. Open Aftervox.xcodeproj in Xcode 16 or later on a Mac. Select the Aftervox scheme.
2. Under Signing & Capabilities, select your Apple development team. Choose a unique bundle identifier if app.aftervox.ios is unavailable. Keep the aftervox URL scheme.
3. Select a connected iPhone with Developer Mode enabled. Press Run. The simulator can be used for UI checks. Test the microphone and Bluetooth routing on hardware.
4. Sign in, complete your profile, and select a track. Tap the mic in the header and say “play song” or “play” followed by an exact title. Tap again to cancel. A single listening session expires after ten seconds.
5. For continuous foreground control open Profile → Hands-free playback, select the language and turn on Listen for Aftervox. Grant microphone and speech permissions. On-device dictation must be available in that language. Try another language if unavailable.

## Voice commands

| Say | Action |
| --- | --- |
| Aftervox continue or Aftervox play song | Resume the selected track or prompt for a title if the queue is empty |
| Aftervox stop | Pause and keep the current position |
| Aftervox skip | Advance using the current queue and autoplay settings |
| Aftervox previous | Go back one track or restart the first track |
| Aftervox play [title] by [artist] | Look for a unique match in the library, then the catalogue if needed |

You can say “Aftervox” first and give the command within four seconds. Only final transcripts trigger actions. The app compares normalized titles and refuses partial or ambiguous matches. Recognition errors can still occur, especially when the speaker is loud. Recognition stops when the app leaves the foreground. The app sends search text to Aftervox and keeps microphone audio on device.

## Backend

The API origin is https://aftervox.ja3.lol in Aftervox/Network.swift. Keep the host guard aligned with that origin. Use the same mobile authorization, library, music, default artwork, friends, collaboration and Jam services as the Android and web clients. Allow the callback aftervox://auth/callback with its flow query parameter in the auth redirect configuration. No server credentials belong in the app.

The native player accepts AAC in M4A and MP3. It downloads the selected track to a temporary file before starting playback and preloads one subsequent track in sequential mode. This adds initial latency and mobile data usage. WebM and Ogg are unsupported. The app requests audio=aac. If your deployed server returns WebM or Ogg, the included Backend/ios-aac.patch adds AAC selection and separate cache keys for these requests. In your Aftervox-Web root run the following, adjusting the relative path if needed.

    git apply --check ../Aftervox-iOS/Backend/ios-aac.patch
    git apply ../Aftervox-iOS/Backend/ios-aac.patch

Test and deploy the backend separately. The audio provider must support AAC. The patch requires the matching Aftervox-Web source. It does not change ordinary Android and web requests.

## Device checklist

Run ./Checks/check.sh for the Swift core checks and, on a Mac with Xcode, an unsigned simulator build. This archive has been syntax checked on Linux. Apple SDK compilation, device signing and end-to-end behavior still need verification.

- Verify provider sign-in, profile editing, sign-out and a second account. Confirm saved libraries and artwork stay separate.
- Test Home, search, likes, playlists, queue changes, repeat, shuffle, autoplay, lyrics, history and optional library sync.
- Set default artwork by photo or HTTPS link. Verify it appears while waiting for artwork, after relaunch and for missing covers.
- Test headset removal, lock screen controls, interruptions, seeking, EQ, 8D panning, sleep timer and crossfade.
- Try each voice command in a quiet room and with the phone speaker playing. Test an empty queue, a duplicate title, a partial title, permission denial and cancellation.
- Use two accounts for Friends and shared playlists, two devices on one account for Connect, and two participants for Jam. Check drift, permissions and restoration after leaving.

This is a source preview. Native navigation, on-device speech and playback differ from Android. Full feature parity and production readiness have not been verified.
