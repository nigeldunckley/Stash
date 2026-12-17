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

On the Mac the App Group is team-prefixed: `9SULDXJVCW.com.nigeldunckley.stash`. macOS 15 and later
only let an app into a `group.` container that its provisioning profile names, and Xcode signs the
Chrome helper and the extensions with the team's wildcard profile, which names none. A
team-prefixed group needs no profile. So the Share and Safari extensions have Mac entitlements
files of their own (`ShareExtension-macOS.entitlements`, `SafariExtension-macOS.entitlements`),
and `AppGroup.identifier` picks the group for the platform. iOS keeps `group.com.nigeldunckley.stash`.
The Mac app still has the old group too: the first time it opens it copies its library and any
waiting saves from the old group folder into the new one, and leaves the old folder as a backup.

1. In Xcode › Settings › Accounts, check the paid team is listed under your Apple ID.
2. Select the **Stash** target › **Signing & Capabilities**, keep **Automatically manage signing**
   on, and choose the paid team (not "Personal Team"). Do this once with **My Mac** and once with
   your iPhone selected, so Xcode registers the App ID, App Group and profiles for both.
3. Run. The app opens straight to your library.

Builds run from Xcode sync with CloudKit's Development database; TestFlight and Developer ID builds
use Production, which starts empty (deploy the schema in the CloudKit Console first). To move a
library across, use Settings › Back Up in the old build and Restore in the new one.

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
- **Opening an item never makes it vanish.** It keeps its place in the list until you leave
  the page, dimmed once it no longer fits the filter (a post read in Unseen, an article started
  in Unread). An article counts as read at 90%, and a video as watched; at that point Stash
  offers to archive it (a "Finished · Archive" message, never automatic). Archive by swiping
  left on iPhone and iPad, from the right-click menu, or with ⌘⌫ (or E with the list focused)
  on Mac; every removal offers Undo, and Archive has Move to Saved.
- **Reader** has font, text size and line width controls, Share, Open original and the item's
  actions. On Mac, the list and reader share a resizable split once the content area reaches
  800 points. Drag the divider or use its accessibility adjustment. Smaller windows show
  the list or reader individually. Focus hides the list and sidebar without reloading the page.
- **The Mac's sidebar** lists each feed under Feeds and each YouTube channel under Channels, with
  what's new in each. Choosing one opens a page of its own; right-click it to mark everything
  read, open its website, copy its address, move a channel to a collection, or unfollow.
- **Feeds** keeps Unseen/All visible, and on iPhone and iPad the choice of feed. More contains Cards/Wire,
  Sort through feeds and Mark all seen. Mark all seen waits five seconds before sending,
  so Undo cancels it during that interval; there's no bulk way to make posts unseen again.
- **Discover** shows new suggestions first. Expired trials are grouped below them, with
  Keep and Stop following actions. Suggestions retain their source explanations.
  They're worked out on the device: a site you've saved, archived or opened from a feed two or
  more times and don't follow is looked up (its feed is found from one of its articles), then
  suggested with its latest posts. Follow, Try for a week, Stop following and Dismiss are kept
  in one synced setting (`discover`). Suggestions start off; Discover has a button to turn them
  on. Each visit looks up the feeds of up to four new sites. Sites like YouTube, Reddit and
  GitHub are never suggested.
- **Watch** keeps the player, position and current queue when moving between the full player,
  mini player, floating window and Picture in Picture. Up next can be reordered for the current
  session. It advances through the queue once and stops at the end. Failed position saves
  remain queued for retry. Chapters and speed per channel remain available; captions are in
  the YouTube player.
- Articles, highlights, reading and watching positions, subscriptions, collections and settings
  are kept in the local store and synced by iCloud. Changes (here or from another device)
  refresh other library views without resetting navigation.

## Where the library lives

`Stash/Store` holds the data layer. It imports no SwiftUI, so it can move into a shared
`StashKit` package when the extensions arrive.

- **SwiftData store** (`StashStore`), mirrored to the CloudKit **private** database
  `iCloud.com.nigeldunckley.stash`. The file is `Library/Application Support/Stash.store` in the
  App Group container (`group.com.nigeldunckley.stash` on iOS, `9SULDXJVCW.com.nigeldunckley.stash` on the Mac); if macOS won't let the app write there it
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
  - every 15 minutes while the Mac app is running, window open or not;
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
- **Following:** on the Mac, the Add sheet (⌘N); on iPhone and iPad, Feeds › More › Follow a
  feed…. Both take a feed address or a website's. For a site,
  Stash reads the page's alternate links (RSS, Atom, JSON Feed), then tries the usual paths
  (`/feed`, `/rss`, `/atom.xml`, `/index.xml`…). A `youtube.com/channel/UC…` link follows the
  channel.
- **Unfollowing** removes the feed and the posts you never looked at. Anything you saw, saved,
  archived, highlighted or started reading stays.
- **OPML:** Settings › Feeds imports (skipping feeds you already follow) and exports, grouped by
  Watch collection.
- **Limits:**
  - the Mac only fetches while Stash is running (quit with ⌘Q stops it);
  - iOS background refresh is best-effort, and doesn't run when the app has been force-quit
    or Low Power Mode is on;
  - each feed brings in what it currently lists, so there's no backfill of older posts;
  - feeds over 10 MB are skipped.
- **Mac, window closed:** closing the last window doesn't quit Stash, and the 15-minute fetch
  timer lives in the app delegate (`Store/Feeds/MacBackground.swift`), not in a window, so feeds,
  new-video notifications and The Edition carry on until you quit with ⌘Q. Settings › On this Mac ›
  Open Stash at login registers the app as a login item (`SMAppService.mainApp`), and a login
  launch hides the window. This replaces the separate login-item helper planned earlier: it's one
  process, so there's no second program writing the CloudKit-synced library.
- **Debug check:** Debug builds can be run with
  `STASH_FEED_CHECK_FOLLOW="<addresses>"` (and optionally `STASH_FEED_CHECK_UNFOLLOW`). The app
  then follows the feeds, fetches twice and prints what it stored.

### Saving and reading on this device

Saving a link stores it as PROCESSING. This device then fills it in (`Store/Articles`).

- **Articles:**
  - `ArticleExtractor` loads the page in a hidden `WKWebView`, so pages built by JavaScript
    and consent redirects work. It allows 20 seconds, plus 1.5 seconds for scripts to finish.
  - It then runs Mozilla's Readability 0.6.0 in the page (vendored, Apache 2.0, in
    `Store/Articles/Readability`).
  - If the web view can't load the page, Stash downloads it directly and reads that instead.
  - Title, author, site, icon, lead image, summary and publish date come from Readability, the
    page's meta tags (Open Graph, Twitter, `author`, `article:published_time`…) and schema.org
    JSON-LD (`ArticleMetadata`).
  - Filling in only adds what's missing: a title you gave, where it's filed and your progress
    are kept.
- **Failures:** a page that can't be read becomes FAILED. Opening it shows "Couldn't open this"
  with Try again (which downloads it again) and Open original.
- **YouTube links** go to Watch. Their title, channel and thumbnail come from YouTube's public
  oEmbed endpoint, with no API key; without it they still play.
- **PDFs** are kept as items and read in the app with PDFKit (`Reader/PDFReaderScreen.swift`):
  - the file is downloaded the first time you open it into the caches folder (`PDFStore`), so it
    opens at once afterwards and offline; the system may clear it, and it's fetched again;
  - files over 150 MB, and addresses that don't give a PDF, show an error with Try again and Open
    in your PDF viewer;
  - the page you're on is kept (a percentage, with the page in the anchor) a moment after you stop
    turning pages, and synced like article progress, so it reopens where you left off. The
    last page counts as finished. Opening on the saved page isn't counted as reading;
  - highlights, search inside the document and reading the text aloud aren't in yet.
- **The queue** (`ArticleQueue`) fills in two items at a time:
  - at launch and on coming back to the app;
  - straight after a save;
  - when an extension leaves a save;
  - when you open a waiting item, which is filled in while the reader waits.
- **Feed posts** without text show a note in the reader. Saving one fetches its full article.

### Share and Safari extensions

- **Share extension** (`ShareExtension`, iPhone, iPad and Mac): Save to Stash from any app's
  Share sheet, with an optional note (kept as a note on the article). Video links say they go to
  Watch.
  - From Safari on iPhone and iPad, `ShareExtension.js` hands over the page's HTML. Stash reads
  the page as you saw it (signed in, past a paywall) instead of loading it again.
  - Safari on the Mac shares only the address.
- **Safari extension** (`SafariExtension`, iPhone, iPad and Mac): a toolbar button that sends
  the page's address and HTML to Stash, and shows "Saved to Stash" on the page.
  - Permissions: `activeTab`, `scripting` and `nativeMessaging`, so it reads a page only when you
    click the button.
  - Turn it on in Safari › Settings › Extensions (Mac) or Settings › Apps › Safari › Extensions
    (iPhone and iPad).
- **How saves reach the library:** neither extension opens the library. The library syncs with
  iCloud, which belongs to the app alone.
  - Each extension writes the save (and any HTML) into the App Group container's
    `PendingSaves` folder (`Shared/PendingSaves.swift`), then posts a Darwin notification.
  - A running app brings it in at once. Otherwise it arrives the next time Stash opens.
  - Code both extensions use lives in `Shared/` (App Group, pending saves, link validation and
    YouTube links), which is compiled into the app and both extensions.
- **Limits:**
  - HTML over 8 MB isn't passed along; the app loads the page itself.
  - A save made while the app is closed reaches your other devices only once Stash has opened
    on the device that made it.
- **Debug check:** Debug builds can be run with `STASH_SAVE_CHECK="<addresses>"`. The app saves
  each, fills it in and prints what it stored.

### Chrome extension (Mac)

`ChromeExtension/` is a Manifest V3 extension in plain JavaScript, with no build step. It works in
Chrome and other Chromium-based browsers: Helium, Ardia, Chromium, Brave, Edge, Vivaldi and Arc.

- **What it does:**
  - The toolbar button saves the page you're on, with its HTML, so Stash reads the page as you saw it (signed in, past a paywall).
  - "Save link to Stash" in a link's right-click menu saves that link.
  - YouTube links go to Watch. A tick on the button and a "Saved to Stash" note on the page confirm the save.
- **Permissions:** `activeTab`, `scripting`, `nativeMessaging` and `contextMenus`. There are no host permissions, so it reads a page only when you click.
- **How saves reach Stash:**
  - The extension sends the page to `StashChromeHost`, a small sandboxed helper inside Stash.app (`ChromeHost/`, in `Contents/Helpers`), using Chrome's native messaging.
  - The helper leaves the save in the App Group's `PendingSaves` folder, as the Safari extension does. The app brings it in at once, or the next time it opens.
  - Pages over 8 MB are saved by address, and the app loads them itself.
- **Without the helper:** if Stash's helper isn't connected, the extension opens `stash://save?url=…`. The app saves the address (without the page), after Chrome asks once whether to open Stash. That's the only thing the `stash:` scheme does, and only for web addresses.

**Setting it up:**

1. In the browser, open its extensions page (`chrome://extensions`; Helium and the others accept the same address), turn on Developer mode, click **Load unpacked** and choose `native/ChromeExtension`.
   - The `key` in its manifest gives it a fixed id (`agejkapccngncekihpcdhpcfkgkinooo`) in every Chromium browser, which the helper allows.
   - Pin it from the puzzle-piece menu so the button is in the toolbar.
2. In Stash, open Settings › Browsers › **Connect…** and pick the browser (or **Other browser…**). Stash then knows where to tell that browser its helper is.
   - The folder panel opens at the browser's folder in `~/Library/Application Support` (for example `Google/Chrome` or `net.imput.helium`). Click **Connect** there, and Stash makes `NativeMessagingHosts` inside it. Choosing the `NativeMessagingHosts` folder itself also works.
   - Stash is sandboxed, so it asks once per browser. It remembers each folder and keeps the file (`com.nigeldunckley.stash.json`) in each pointing at the copy of Stash you last opened.
   - That means a Debug build from Xcode points them at its own copy. Open the copy you want the browsers to use last.
   - Connect each browser you use; Disconnect removes the file from that browser's folder.
3. Restart the browser if it was open, then click the Stash button on any page.

Publishing the extension privately on the Chrome Web Store (unlisted, or limited to testers) is optional later. It would install without Developer mode, and its id would then be the Web Store's, which `ChromeConnection.extensionID` would need to match.

The helper writes into the Mac's team-prefixed App Group, `9SULDXJVCW.com.nigeldunckley.stash`, which needs no provisioning profile (see Signing above). If it can't, the helper can't write the save and the extension shows "Stash couldn't save this page". Chrome logs the reason from the helper's standard error.

### YouTube

Stash talks to YouTube with the official YouTube Data API v3 and your own key, as the server
did. Stash ships with no key. Channel feeds (new videos) never need one.

- **What the key does** (`Store/YouTube/YouTubeAPI.swift`):
  - the Add sheet (Watch's add box on iPhone and iPad) finds channels by name (`search.list`, 100 units), by @handle, by a
    `youtube.com/user/…` address, or from one of their videos (`channels.list`/`videos.list`,
    1 unit). A `/channel/UC…` link still works with no key.
  - new videos are checked (`YouTubeVideoChecks`, 1 unit per 50): made for kids (no watch
    history is kept: progress, watched and seen dates are cleared,
    and later position saves are skipped), embeddable (if not, the player says so and
    offers YouTube), still available, their length and whether they're Shorts. It runs after every feed
    run (free when nothing is waiting) and after a video is saved; after a failure it waits
    30 minutes, or 3 hours when the quota is used up.
  - Google allows 10,000 units a day per project, reset at midnight Pacific time.
- **Importing your subscriptions** (Settings › YouTube, or the Watch channel list):
  - **Sign in to Google…** uses OAuth for native apps (PKCE, the read-only `youtube.readonly`
    scope, no client secret) in the system sign-in sheet, reads your subscriptions once and
    forgets the token (`Store/YouTube/GoogleSignIn.swift`). Run it again to pick up new ones.
  - **Google Takeout:** export "YouTube and YouTube Music › subscriptions" at
    takeout.google.com and choose `subscriptions.csv`. Needs no key or client id.
  - Both skip channels you already follow, and never change anything on YouTube.
- **Keys:** built into the app from `native/Secrets.xcconfig`, which git ignores (the repository
  is public). `Stash.xcconfig` includes it if it's there:

  ```
  YOUTUBE_API_KEY = AIza…
  GOOGLE_CLIENT_ID = 1234-abc.apps.googleusercontent.com
  ```

  Without the file the app builds with neither, and Settings › YouTube asks for them; those are
  kept in the Keychain and synced by iCloud Keychain (`YouTubeKeys`). Anything entered in
  Settings wins over a built-in key.
- **No transcripts:** the API only lets a video's owner download captions, and Stash doesn't
  read them from YouTube's pages. Captions are in the player.

**Setting it up once:**

1. At console.cloud.google.com create a project (or use an existing one), then APIs & Services ›
   Library › **YouTube Data API v3** › Enable.
2. APIs & Services › Credentials › Create credentials › **API key**. Restricting it to the
   YouTube Data API v3 is a good idea. Put it in `native/Secrets.xcconfig` as `YOUTUBE_API_KEY`
   (or paste it in Stash › Settings › YouTube › API key).
3. For importing: OAuth consent screen › External, add yourself as a test user and the
   `youtube.readonly` scope. Then Credentials › Create credentials › OAuth client ID ›
   **iOS**, bundle id `com.nigeldunckley.stash`. Put its client id (ending
   `.apps.googleusercontent.com`) in `Secrets.xcconfig` as `GOOGLE_CLIENT_ID`, or in Settings › YouTube. The same id works on the Mac.

### Notifications

Local notifications, so there's no server and no push. Both are off until you turn them on in
Settings › Notifications (per device); the system asks for permission the first time.

- **The Edition is out:** a weekly `UNCalendarNotificationTrigger` on the issue's day and hour
  (Settings › The Edition). The system repeats it, so it arrives with Stash closed. It's rescheduled
  whenever the day or hour changes. Tapping it opens the issue.
- **New videos:** after a feed run, videos it found are announced together
  (`Store/Notifications/NotificationContent.swift`): one by channel name, several as a count.
  Not announced: Shorts, videos older than three days, and a channel's first fetch (so following
  a channel or importing many doesn't announce a back catalogue). Tapping it opens Watch.
  It only fires when a run happens: on the Mac while Stash is open, on iPhone and iPad when iOS
  lets the background refresh run.
- Banners don't show while Stash is the frontmost app.

There's no import from the old server: the library starts empty.

## Motion and accessibility

Native iPhone navigation uses the system transition. Mac article changes fade over 150ms;
list changes take 200ms, Focus and sidebar changes 250ms, and player changes 300ms.
Save feedback lasts 280ms, with no rotation or blur trail. Archive removes the row and briefly
marks its destination. Reduce Motion uses fades and disables repeating loading effects.

iPhone controls have at least a 44-point target. Reader text follows Dynamic Type as well as
its own text-size setting. Rows expose selection to VoiceOver; errors have retry controls,
and feedback with Undo stays visible while VoiceOver is running.

Useful Mac shortcuts: ⌘N opens the Add sheet (save a link, or follow a site or
channel; Return does the first thing it offers, ⌘Return the second), ⌘+ / ⌘− changes reader text size, ⌥⌘F toggles Focus,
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
