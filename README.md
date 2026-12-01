# OmaHome

A phone remote for a couch WoW setup, as a sideloaded iPhone app: a Capacitor 8 shell around the remote page a
Mac serves on the home network, plus the things only an app can do (a keyboard that doesn't shove the page,
real haptics, hold-to-talk chat, a lock-screen card with Talk and Reload).

- Built unsigned by GitHub Actions (`.github/workflows/ios-build.yml`), signed and installed with Sideloadly.
- First run asks for the pairing link; the address and key stay in the phone's Keychain. Nothing private is in
  this repo or the build.
- `ios/App/tools/wire_project.rb` adds the Swift files and the `OmaHomeActivity` widget to the Xcode project;
  `ios/App/tools/pixpng.py` draws the lock card's pixel icons.
