# Stash for iPhone and Mac

A native SwiftUI app for Stash. One Xcode project builds the iPhone, iPad and Mac app.
There's no server and no sign-in: the library lives on each device and syncs through your
iCloud account (see **Where the library lives** below).

## Run it

1. Double-click `Stash.xcodeproj` to open it in Xcode.
2. Click **Stash** at the top of the left-hand list, then the **Signing & Capabilities** tab.
   Under **Team**, choose your name (Personal Team). If your name isn't there, choose
   **Add an Account…** and sign in with your Apple ID.
3. Choose where to run it from the device menu at the top of the window:
   - **My Mac** for the Mac app.
   - Your **iPhone**, plugged in by cable (or on the same Wi-Fi once it has been plugged in once).
4. Press **Run** (the ▶ button, or ⌘R).

The first time on iPhone:
- Turn on **Developer Mode**: Settings › Privacy & Security › Developer Mode, then restart the phone.
- After installing, open Settings › General › VPN & Device Management, tap your Apple ID and tap **Trust**.

## Signing with the paid developer account

The app uses capabilities a free Personal Team can't sign: push notifications, an App Group
(`group.com.nigeldunckley.stash`), a shared Keychain group, Associated Domains for
`stash.nigeldunckley.com`, iCloud key-value storage, and CloudKit with the container
`iCloud.com.nigeldunckley.stash`. iOS also has the remote-notification background mode, which
CloudKit's silent pushes need. They are declared in
`Stash-iOS.entitlements` and `Stash-macOS.entitlements`.

1. In Xcode › Settings › Accounts, check the paid team is listed under your Apple ID.
2. Select the **Stash** target › **Signing & Capabilities**, keep **Automatically manage signing**
   on, and choose the paid team (not "Personal Team"). Do this once with **My Mac** and once with
   your iPhone selected, so Xcode registers the App ID, App Group and profiles for both.
3. Run. The app opens straight to your library.

iPhone and iPad builds go out through TestFlight; the Mac app is exported with Developer ID,
notarised and shared as a direct download. `Stash/PrivacyInfo.xcprivacy` is the privacy manifest.

## What's in it

- **Home** puts unfinished articles and videos first, followed by a short view of new posts,
  new videos and unread saves. The Edition has a smaller link while the issue is available.
- **Read** has Feeds and Saved, with Highlights, Discover, Archive and The Edition under More
  on iPhone. **Watch** has Latest and Saved, with a separate menu for collections. Home, Read,
  Watch and Settings keep their places in the iPhone tab bar.
- **Saved** supports All, Unread and In progress, plus search. Add link opens the same save
  form throughout the app. Failed saves keep the address; accepted links show when the
  article is being prepared.
- **Reader** has font, text size and line width controls, Share, Open original and the item's
  actions. On Mac, the list and reader share a resizable split once the content area reaches
  800 points. Drag the divider or use its accessibility adjustment. Smaller windows show
  the list or reader individually. Focus hides the list and sidebar without reloading the page.
- **Feeds** keeps Unseen/All and the source filter visible. More contains Cards/Wire,
  Sort through feeds and Mark all seen. Mark all seen waits five seconds before sending,
  so Undo cancels it during that interval; there's no bulk way to make posts unseen again.
- **Discover** shows new suggestions first. Expired trials are grouped below them, with
  Keep and Stop following actions. Suggestions retain their source explanations.
- **Watch** keeps the player, position and current queue when moving between the full player,
  mini player, floating window and Picture in Picture. Up next can be reordered for the current
  session. It advances through the queue once and stops at the end. Failed position saves
  remain queued for retry. Transcript, chapters and speed per channel remain available.
- Articles, highlights, reading and watching positions, subscriptions, collections and settings
  are kept in the local store and synced by iCloud. Changes (here or from another device)
  refresh other library views without resetting navigation.

## Where the library lives

`Stash/Store` holds the data layer. It imports no SwiftUI, so it can move into a shared
`StashKit` package when the extensions arrive.

- **SwiftData store** (`StashStore`), mirrored to the CloudKit **private** database
  `iCloud.com.nigeldunckley.stash`. The file is `Library/Application Support/Stash.store` in the
  App Group container `group.com.nigeldunckley.stash`; if macOS won't let the app write there it
  uses the app's own Application Support folder instead, still synced. If CloudKit itself can't
  start (an unsigned build, no iCloud account) the library stays on the device, and
  Settings › Library says why. File paths are always explicit: SwiftData's default
  `default.store` is shared by unsandboxed Mac apps.
- **Models** (`StoreModels.swift`): `StoredItem` (articles and videos, with the article HTML in
  external storage), `StoredHighlight`, `StoredSubscription`, `StoredCollection` (Watch
  collections), and `StoredSetting` (a JSON value per key, holding what the server kept as
  personalization: `watch` and `edition`).
- **CloudKit rules**: every attribute is optional or has a default, relationships are optional
  with inverses, and nothing uses `@Attribute(.unique)`. Add new attributes the same way; never
  rename or delete one once it has shipped (CloudKit's schema only grows).
- **Deterministic ids** (`StableID`): an item's id is the SHA-256 (hex) of its normalised
  address, a subscription's the SHA-256 of its normalised feed address. Normalising lower-cases
  the scheme and host, drops `www.`, default ports, fragments, `utm_` tracking (and Twitter's
  `s`/`t`), sorts the query and drops trailing slashes. Saving the same link on two devices
  therefore writes the same record.
- **Merging** (`StoreMerge`): CloudKit can still bring in two copies with one id. On launch and
  after every import (`NSPersistentStoreRemoteChange`) copies are folded together: the most
  recently updated copy wins, reading progress keeps the furthest point, and highlights from
  every copy are kept. Every write sets `updatedAt` and calls `LibraryChanges.shared.publish()`.
- **Search** (`LibraryQuery`): the web app's search language, parsed and matched in plain
  Swift with the server's meanings (`is:reading` is 2–98% read, `in:trash` is deleted in the last
  14 days, newest saved first by default, offset cursors). `test-native.sh` checks every query
  the screens send.
- **Facades** (`Stash/API`): `Library`, `Watch`, `Highlights`, `Personalization` and
  `ReaderBridge` keep the signatures the screens used with the server, now backed by the store.

### Fetching feeds on this device

Each device fetches the feeds and YouTube channels you follow itself (`Store/Feeds`). There's
no server. What one device brings in reaches the others through iCloud, and an item's id is
worked out from its link, so two devices fetching the same post write one item.

- **Formats:** RSS 2.0 (and RSS 1.0), Atom and JSON Feed, including full-text
  `content:encoded`, `media:thumbnail`/`media:content`/enclosure images, and YouTube channel
  feeds. Relative links are made absolute. A feed's full text is stored with the post, so
  full-text feeds open in the reader now. Posts from summary-only feeds open the "not
  downloaded yet" page until Phase 3.
- **When:**
  - at launch;
  - on coming back to the app, if the last run was over 10 minutes ago;
  - on pull to refresh (or ⌘R) in Feeds, Home and Watch;
  - straight after following a feed or channel;
  - every 15 minutes while the Mac app is open;
  - in the background on iPhone and iPad (`BGAppRefreshTask` `com.nigeldunckley.stash.feeds`,
    asked for every 30 minutes; iOS decides when it actually runs).
- **How:**
  - only one run at a time across the app, with up to 6 feeds fetched at once;
  - conditional GETs (`If-None-Match`/`If-Modified-Since`), and a 304 changes nothing;
  - a permanent redirect (301/308) updates the feed's address, and its posts follow;
  - a failing feed backs off: 15 minutes, doubling each time, up to a day;
  - the User-Agent is `Stash/<version> (<platform>; feed reader)`.
- **Your state is never overwritten:** a post already in the library only gets missing details
  filled in. Whether it's been seen, read, saved or archived stays as it is.
- **Shorts:** a channel set to leave Shorts out skips entries whose link is a `/shorts/`
  address. Settings › Watch › Hide Shorts hides them everywhere.
- **Following:** Feeds › More › Follow a feed… takes a feed address or a website's. For a site,
  Stash reads the page's alternate links (RSS, Atom, JSON Feed), then tries the usual paths
  (`/feed`, `/rss`, `/atom.xml`, `/index.xml`…). A `youtube.com/channel/UC…` link follows the
  channel.
- **Unfollowing** removes the feed and the posts you never looked at. Anything you saw, saved,
  archived, highlighted or started reading stays.
- **OPML:** Settings › Feeds imports (skipping feeds you already follow) and exports, grouped by
  Watch collection.
- **Limits:**
  - the Mac only fetches while Stash is open;
  - iOS background refresh is best-effort, and doesn't run when the app has been force-quit
    or Low Power Mode is on;
  - each feed brings in what it currently lists, so there's no backfill of older posts;
  - feeds over 10 MB are skipped.
- **Follow-up:** a Mac login-item helper that fetches while the app is closed, ready for
  notifications in Phase 5.
- **Debug check:** Debug builds can be run with
  `STASH_FEED_CHECK_FOLLOW="<addresses>"` (and optionally `STASH_FEED_CHECK_UNFOLLOW`). The app
  then follows the feeds, fetches twice and prints what it stored.

### Paused until later phases

- Fetching saved articles (Phase 3): Save a Link stores the address, titled with the site, and
  the reader shows a short "not downloaded yet" page with a link to the original.
- YouTube (Phase 4): importing subscriptions, searching for channels, looking up @handles,
  transcripts and the made-for-kids/embeddable checks. A `youtube.com/channel/UC…` link can
  still be followed, and its feed is fetched, since its address is known without asking YouTube.
- The Edition's notifications (Phase 5), and Discover's suggestions (later). Discover says it's coming
  back soon.

There's no import from the old server: the library starts empty.

## Motion and accessibility

Native iPhone navigation uses the system transition. Mac article changes fade over 150ms;
list changes take 200ms, Focus and sidebar changes 250ms, and player changes 300ms.
Save feedback lasts 280ms, with no rotation or blur trail. Archive removes the row and briefly
marks its destination. Reduce Motion uses fades and disables repeating loading effects.

iPhone controls have at least a 44-point target. Reader text follows Dynamic Type as well as
its own text-size setting. Rows expose selection to VoiceOver; errors have retry controls,
and feedback with Undo stays visible while VoiceOver is running.

Useful Mac shortcuts: ⌘N adds a link, ⌘+ / ⌘− changes reader text size, ⌥⌘F toggles Focus,
and Esc leaves Focus. Feeds and Saved retain their existing arrow-key navigation and item actions.

## For developers

- `Stash/Store`: the local store, search and merging (above). `Stash/API`: the facades the
  screens call. Nothing in the app talks to the Stash server any more.
- `Stash/Reader/reader.js` is the web app's reader, built from `packages/appreader`:
  `cd packages/appreader && yarn build-stash-app` (after `yarn install` at the repo root).
  Rebuild it when the web reader changes.
- `Stash/API/Edition.swift` is a port of the web's `lib/edition` (schedule and ranking).
  Keep the two in step if either changes; both store issues in personalization `edition`.
- The project uses Xcode 16's folder sync: new files in `Stash/` are picked up automatically.
- Look and feel: `Stash/Views/Theme.swift` holds the colours (`Color.st…`, copied from the
  web's `stitches.config.ts`), the type scale and corner radii. Shared pieces (rows, the
  segmented control, text buttons, the capture field, empty boxes, counts and headings) are
  in `Stash/Views/Components`. Use these rather than system fonts or controls.
- `Stash/Fonts` has Geist, Geist Mono and Newsreader (SIL OFL, licences alongside), cut to
  static weights from the web's variable fonts and registered at launch by `StashFonts`.

## Checks and isolated preview

Run `native/scripts/test-native.sh` from the repository. It compiles the production list,
queue, save-form and search-language logic into standalone test harnesses, then checks the
reader's JavaScript request/reply bridge. It needs Swift and Node and touches no library.

For a Mac visual preview with sample data, build Debug with a separate bundle identifier
and the `STASH_PREVIEW` compilation condition:

```sh
xcodebuild -project native/Stash.xcodeproj -scheme Stash -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath /tmp/stash-preview \
  PRODUCT_BUNDLE_IDENTIFIER=com.nigeldunckley.stash.preview PRODUCT_NAME='Stash Preview' \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG STASH_PREVIEW' CODE_SIGNING_ALLOWED=NO build
codesign --force --deep --sign - '/tmp/stash-preview/Build/Products/Debug/Stash Preview.app'
```

The Preview menu switches between minimum, compact and standard Mac window sizes.

The preview uses an in-memory store seeded with sample articles, videos, subscriptions and
collections (`AppPreview.seed`). It is never saved or synced, and doesn't touch your library.
The same fixture mode can be enabled with `--preview` in a Debug build. Release builds do not
include it. Use the normal bundle identifier and compilation conditions for the real app.

### Visual checks, 21 October 2026

Checked the isolated Mac preview at 640-point and 1,240-point window widths: Home,
compact sidebar navigation, Saved, split reader, Focus, font size and line width,
accessible divider adjustment, save validation/correction/success, archive and Undo,
and Feeds controls. Checked that Up next stops at the end, that returning to Watch
keeps the current video and position, and that expanding a paused video stays paused.

The iOS Simulator release target compiles. The 28 October 2026 redesign was also
built and launched on iPhone 17 Pro and iPad Pro 13-inch simulators with isolated
fixture data. The visual check used sample library data, not the signed-in personal
library; articles without image URLs show typographic covers rather than photography.
