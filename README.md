# Pawlaroid for iOS

The iPhone and iPad app for [Pawlaroid](https://github.com/gcrevell/pawlaroid-server), which backs up your iCloud photos to your own server. The Setup page checks the server's address and signs in with your username and password, or with the pairing code the Devices page shows under its QR code. Scanning that QR code with the Camera app opens a `pawlaroid://pair` link, which fills in the server and code. So does choosing a photo or screenshot of the QR code, which Pawlaroid reads itself and which needs no access to your photo library. A link that arrives while it's signed in asks before replacing the server. Once you confirm the server, Pawlaroid opens on Uploads, which shows the photos on your iPhone or iPad, newest first, under a header for each recent day and each month. It asks for access to your photos there, and says what to do when access is off or covers only some of them. A badge on each photo says where its backup stands: queued, uploading, with the share sent so far, uploaded, couldn't upload or skipped, which is one your settings leave out. A card at the top says how the whole backup is going, with how many photos are uploaded, uploading and queued. When photos are waiting, it has a **Back up now** button. When your server can't be reached or is out of space, it says so and what to do. Once you scroll down, a handle at the right edge moves through the whole library. While you hold it, bars show how many photos each month has and how much of each is uploaded, and a bubble names the date you're at and says how many photos are there. The gear there opens Settings, with your server and account. Backup settings there says what to upload, such as videos, screenshots and edits, and how often to check your whole library against the server. It applies to every device on your account. You can turn things on and off, change numbers and choose what to upload for an edit. An admin can also change where the server saves photos and the largest file it accepts, which apply to every account. Photos are backed up [when you tap **Back up now**](#how-backing-up-works), and from time to time while the app is closed.

<img src="docs/setup.png" width="250" alt="Pawlaroid's Setup page on an iPhone 18 Pro Max, with an empty Address field and the Check server button turned off"> <img src="docs/uploads.png" width="250" alt="Pawlaroid's Uploads page on an iPhone 18 Pro Max, with a card that says Backing up, 3 of 6, above six photos of flowers and waterfalls. Three have the check badge of an uploaded photo, and three say how much of them is sent">

## How backing up works

A backup runs when you tap **Back up now** on Uploads, and [from time to time while the app is closed](#while-the-app-is-closed). Opening the app doesn't start one. A backup:

1. Reads your backup settings, and downloads the list of what the server has if that's due.
2. Finds the photos that are new or changed since the last backup, and asks the server about them.
3. Exports each one's files that the server doesn't have, describes the photo to it, and queues the files it's missing. For a photo it already has, the small file that describes the edit says whether the edited ones changed, so marking a favorite sends only the photo's details.
4. Hands the queued files to iOS, which goes on uploading them while you use other apps. Swiping Pawlaroid away stops them until the next backup.

It stops exporting while 100 files or 2 GB wait to upload, so that exports don't fill your phone. When the server doesn't answer or is full, it stops until the next backup starts, or until you tap **Try again** on the card that says the server is out of space. While the server can't be reached, iOS keeps trying to send the files it already has. With Pawlaroid open, it also looks for the server every 10 seconds, and goes on with a backup you started once it answers.

### After you leave the app

A backup you started goes on after you leave Pawlaroid, and iOS shows how many photos are uploaded in a Live Activity. Stopping it there ends the backup, though the files iOS already has go on uploading. iOS can also end it early, for example when it makes no progress for a while. If iOS won't run it in the background, it goes on only while Pawlaroid is open. The simulator never runs it, so check this on an iPhone.

### While the app is closed

iOS starts Pawlaroid for two kinds of backup, and decides when:

- **A refresh** lasts about 30 seconds, a few times a day at most. It stops once 10 files wait to upload.
- **A processing task** can last minutes, and works through a larger backlog. It runs while the phone is charging and has a network connection, usually when nobody's using it.

When iOS ends one early, the photo being prepared waits for the next backup, and the files iOS already has go on uploading. iOS runs neither after you swipe Pawlaroid away, until you open it again, and neither if Background App Refresh is off for it in the Settings app.

A list of what the server has, the queue and the exported files stay on the phone, in the app's own storage. An export is deleted once it's uploaded. None of it goes in the phone's iCloud backup, and your photo library is never changed. Signing out, or pairing with another server, stops the backup and deletes all of it. Photos already on the server stay there.

## Requirements

- Xcode 27 or later
- An iPhone or iPad on iOS 27 or later
- An Apple ID signed in to Xcode. A free Personal Team is enough.

## Install on your iPhone

1. Open `Pawlaroid.xcodeproj` in Xcode.
2. Select the **Pawlaroid** target, open **Signing & Capabilities**, and pick your team under **Team**. If Xcode says the bundle ID is taken, change `com.pawlaroid.Pawlaroid` to something unique.
3. Connect your iPhone with a cable, or pair it over Wi-Fi in **Window › Devices and Simulators**, and select it as the run destination.
4. Press **⌘R**. The first time, iOS asks you to turn on **Developer Mode** (Settings › Privacy & Security › Developer Mode) and restart.

Once your iPhone is paired, you can build, install and open the app over Wi-Fi or a cable, with the **Run on iPhone** action in [T3 Code](https://t3.codes) or from the command line:

```sh
scripts/run-on-phone
```

It finds the paired iPhone that's in reach, and the team signed in to Xcode. If it finds more than one of either, set `PAWLAROID_DEVICE` to the phone's name or UDID, or `DEVELOPMENT_TEAM` to your team ID. Set `BUNDLE_ID` to use a bundle ID other than `com.pawlaroid.Pawlaroid`. The phone has to be unlocked for the app to open.

The app it installs is called **Pawlaroid Dev** and has an orange icon, so you can tell it from a TestFlight build. The two are separate apps only if their bundle IDs differ. With the same one, each replaces the other.

## Ship to TestFlight

Needs a paid Apple Developer Program membership. Once, in [App Store Connect](https://appstoreconnect.apple.com/apps), create the app: **+ › New App**, platform iOS, name **Pawlaroid**, your bundle ID, and any SKU (e.g. `pawlaroid`). If the bundle ID isn't in the list, register it under [Identifiers](https://developer.apple.com/account/resources/identifiers/list) first. Then, for each build:

```sh
scripts/testflight
```

It archives a Release build and uploads it. It picks the team and bundle ID the same way `scripts/run-on-phone` does. It also reads `DEVELOPMENT_TEAM` and `BUNDLE_ID` from a `.env` file at the top of your checkout, if there is one. Git ignores it, and builds from worktrees read it too. Once App Store Connect finishes processing, the build shows up under **TestFlight**.

Xcode's sign-in can lapse, and the upload then fails with "Failed to Use Accounts". To sign and upload without it, create an API key with the Admin role in App Store Connect under [Users and Access › Integrations](https://appstoreconnect.apple.com/access/integrations/api). Save its `.p8` file as `~/.appstoreconnect/private_keys/AuthKey_<key ID>.p8`, and put `ASC_KEY_ID=<key ID>` and `ASC_ISSUER_ID=<issuer ID>` in `.env`. If the file is somewhere else, set `ASC_KEY_PATH` to its full path.

A build of a commit that the Version workflow tagged `v2026.12.19` is version 2026.12.19. A build from a branch is the next version `main` hasn't used this month, 2026.12.20 in that case. Each build number is one more than the highest that version has used. The script records each upload under `refs/testflight/` in your clone, and with an API key it also asks App Store Connect, so a fresh clone or another Mac carries on from there. `scripts/testflight --dry-run` prints the version and build number without building anything.

`scripts/testflight` is shared by all of gcrevell's iOS apps, copied from the private `gcrevell/ios-template`, so change it there first. What's specific to Pawlaroid is in `scripts/testflight.conf`. The **TestFlight** action in `t3.json` runs it from [T3 Code](https://t3.codes).

`scripts/build` picks between the two: on a branch it runs the app on your iPhone, and on `main` it asks whether to do that or upload to TestFlight. Pass `phone` or `testflight` to skip the question.

## Plain http to a home server

A server on your home network usually has no certificate, so Pawlaroid connects to it over plain `http://`. App Transport Security allowed that on an iPhone on iOS 27.3 (December 9, 2026), with `NSAllowsLocalNetworking` in `Pawlaroid/Info.plist` and without it:

| Address | With `NSAllowsLocalNetworking` | Without it |
|---|---|---|
| A LAN IP address, like `http://192.168.1.20:7875` | ✅ Allowed | ✅ Allowed |
| A `.local` name, like `http://pi.local:7875` | ✅ Allowed | ✅ Allowed |
| A name with no dots, like `http://pawlaroid:7875` | ✅ Allowed | ✅ Allowed |

That matches Apple's docs, which say ATS doesn't apply to these addresses. The app keeps the key anyway, since it's the one Apple's docs give for local addresses. The phone has to be on the same network as the server, with Pawlaroid allowed under **Settings › Privacy & Security › Local Network**. A `.local` name won't resolve over a VPN that doesn't carry Bonjour.

## Build and test a change

Build for the simulator from the command line:

```sh
xcodebuild -project Pawlaroid.xcodeproj -scheme Pawlaroid \
  -destination 'generic/platform=iOS Simulator' build
```

The build should finish with no warnings. Run the unit tests on a simulator:

```sh
xcodebuild -project Pawlaroid.xcodeproj -scheme Pawlaroid \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro Max' test
```

Then run the app from Xcode on an iPhone and an iPad simulator, and check that each screen you changed looks right on both. What only a real phone shows (App Transport Security, the Local Network prompt, the Camera app, reading a QR code from a photo, which Vision can't do in the simulator) is checked by hand.
