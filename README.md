# OmaHome

A phone remote for a couch WoW setup, as a sideloaded iPhone app: a Capacitor 8 shell around the remote page a
Mac serves on the home network, plus the things only an app can do (a keyboard that doesn't shove the page,
real haptics, hold-to-talk chat, alerts you can hold open and answer, a quiet lock-screen card).

- Built unsigned by GitHub Actions (`.github/workflows/ios-build.yml`), signed and installed with Sideloadly.
- First run asks for the pairing link; the address and key stay in the phone's Keychain. Nothing private is in
  this repo or the build.
- `ios/App/tools/wire_project.rb` adds the Swift files and the `OmaHomeActivity` widget to the Xcode project;
  `ios/App/tools/pixpng.py` draws the lock card's pixel icons.
- The alert kind icons are from game-icons.net by Lorc and Delapouite, CC BY 3.0
  (https://creativecommons.org/licenses/by/3.0/), recoloured.
- `ios/App/tools/appicon.py` re-renders the app icon from Aang's campfire (90x90 art at 11x, nearest-neighbour).
- `ios/App/tools/omv1_vector.py` prints reference trackpad packets; `tools/omv1check` prints the same from the app's
  Swift, and the build compares them (bytes identical to Aang's `Laptop.movePacket`).
- Native plugins (in the app target, see `CONTRACT.md`): `OmaSpeech` (hold-to-talk), `OmaMouse` (UDP fast lane),
  `OmaApp` (version, sideload expiry, lock card, `open`/`resume`). The lock card and the iOS 18 Control Center
  buttons share the `OmaHomeActivity` extension.
