#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
stash_test_dir=$(mktemp -d)
trap 'rm -rf "$stash_test_dir"' EXIT
swiftc -swift-version 5 -parse-as-library \
  native/Stash/API/Models.swift native/Stash/API/ItemList.swift \
  native/Stash/API/LibraryChanges.swift native/Stash/API/LinkCapture.swift native/Shared/LinkValidation.swift native/Shared/YouTubeLink.swift \
  native/Stash/API/QueueOrder.swift native/Tests/NativeRegression.swift \
  -o "$stash_test_dir/native-regression"
"$stash_test_dir/native-regression"
swiftc -swift-version 5 -parse-as-library \
  native/Stash/API/StashAPI.swift native/Tests/RequestJSONRegression.swift \
  -o "$stash_test_dir/request-json-regression"
"$stash_test_dir/request-json-regression"
swiftc -swift-version 5 -parse-as-library \
  native/Stash/API/Models.swift native/Stash/Store/LibraryQuery.swift \
  native/Tests/LibraryQueryRegression.swift \
  -o "$stash_test_dir/library-query-regression"
"$stash_test_dir/library-query-regression"
swiftc -swift-version 5 -parse-as-library \
  native/Stash/Store/StableID.swift native/Shared/YouTubeLink.swift \
  native/Tests/StableIDRegression.swift \
  -o "$stash_test_dir/stable-id-regression"
"$stash_test_dir/stable-id-regression"
swiftc -swift-version 5 -parse-as-library \
  native/Stash/Store/Feeds/FeedDates.swift native/Stash/Store/Feeds/FeedParser.swift \
  native/Stash/Store/Feeds/FeedDiscovery.swift native/Stash/Store/Feeds/OPML.swift \
  native/Tests/FeedParserRegression.swift \
  -o "$stash_test_dir/feed-parser-regression"
"$stash_test_dir/feed-parser-regression"
swiftc -swift-version 5 -parse-as-library \
  native/Stash/Store/StoreModels.swift native/Stash/Store/Articles/ArticleStates.swift \
  native/Stash/Store/Articles/ArticleMetadata.swift native/Stash/Store/Feeds/FeedParser.swift \
  native/Stash/Store/Feeds/FeedDates.swift native/Shared/AppGroup.swift native/Shared/LinkValidation.swift \
  native/Shared/PendingSaves.swift native/Shared/YouTubeLink.swift native/Tests/ArticleRegression.swift \
  -o "$stash_test_dir/article-regression"
"$stash_test_dir/article-regression"
swiftc -swift-version 5 -parse-as-library native/ChromeHost/NativeMessaging.swift native/Shared/*.swift \
  native/Tests/ChromeHostRegression.swift -o "$stash_test_dir/chrome-host-regression"
"$stash_test_dir/chrome-host-regression"
swiftc -swift-version 5 -parse-as-library \
  native/Stash/Store/YouTube/YouTubeChannel.swift native/Stash/Store/YouTube/YouTubeResources.swift \
  native/Stash/Store/YouTube/GoogleSignIn.swift native/Stash/Store/Feeds/YouTubeTakeout.swift \
  native/Stash/API/AddInput.swift \
  native/Shared/YouTubeLink.swift native/Tests/YouTubeRegression.swift \
  -o "$stash_test_dir/youtube-regression"
"$stash_test_dir/youtube-regression"
swiftc -swift-version 5 -parse-as-library \
  native/Stash/Store/Articles/PDFStore.swift native/Tests/PDFRegression.swift \
  -o "$stash_test_dir/pdf-regression"
"$stash_test_dir/pdf-regression"
swiftc -swift-version 5 -parse-as-library \
  native/Stash/Store/Notifications/NotificationContent.swift native/Tests/NotificationRegression.swift \
  -o "$stash_test_dir/notification-regression"
"$stash_test_dir/notification-regression"
swiftc -swift-version 5 -parse-as-library \
  native/Stash/Store/Discover/SuggestionRanking.swift native/Tests/DiscoverRegression.swift \
  -o "$stash_test_dir/discover-regression"
"$stash_test_dir/discover-regression"
node native/Tests/reader-bridge.cjs
node native/Tests/player-captions.cjs
swiftc -swift-version 5 -parse-as-library \
  native/Stash/Store/StoreModels.swift native/Stash/Store/StoreMerge.swift native/Stash/Store/LibraryBackup.swift \
  native/Tests/LibraryBackupRegression.swift \
  -o "$stash_test_dir/library-backup-regression"
"$stash_test_dir/library-backup-regression"
