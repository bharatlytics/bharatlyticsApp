# App updates from the Bharatlytics server

Devices update the app themselves. You build an APK, upload it on the web **Devices** page
("Mobile app → Upload new version"), and every signed-in device of your organisation
installs it. Devices check every 4 hours; "Update app" on a device's Control tab makes it check
right away.

## One-time: create the release signing key

Android installs an update only if it is signed with the **same key** as the app already
installed. Release builds are currently signed with the debug key of whichever machine built
them, so updates break as soon as a different machine builds the APK. Create one release key and
use it for every build from now on.

1. Create the key, then pick and remember the passwords it asks for:

   ```bash
   keytool -genkey -v -keystore ~/bharatlytics-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias bharatlytics
   ```

2. Create `android/key.properties`. Git ignores this file, so it is never committed:

   ```properties
   storeFile=/home/<you>/bharatlytics-release.jks
   storePassword=<the store password>
   keyAlias=bharatlytics
   keyPassword=<the key password>
   ```

3. **Back up the `.jks` file and both passwords somewhere safe.** If they are lost, no device
   can be updated again without uninstalling the app first.

When `android/key.properties` is missing, release builds fall back to the debug key. That is fine
for testing, but those builds can only update devices that were installed from the same machine.

## Every release

1. Raise the build number in `pubspec.yaml`, which is the number after `+`, for example
   `1.1.0+2` → `1.1.1+3`. The server refuses an APK whose build number is not higher than the
   last upload, because Android cannot install an older build over a newer one.
2. Build one universal APK:

   ```bash
   flutter build apk --release
   ```

   Don't use `--split-per-abi`, which changes the build number of each APK.
3. Upload `build/app/outputs/flutter-apk/app-release.apk` on the web Devices page.

## Each device, once

- **Last manual install:** install an APK of version 1.1.0 or later by hand one last time, because
  older versions can't update themselves. If you switched to the release key, uninstall the old
  app first, since Android won't replace an app signed with a different key.
- **First update:** Android asks to allow **Install unknown apps** for Bharatlytics, and then asks
  someone to tap **Install**.
- **Later updates:** on Android 12 and later, once the app has installed itself, updates usually
  go through without a tap. For fully silent updates on every Android version, set the app as
  the tablet's *device owner* when the tablet is set up. That needs a factory-reset tablet.

The Devices page shows each device's app version, marks devices that are behind with
"Update available", and shows how many devices are up to date.
