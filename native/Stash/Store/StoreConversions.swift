import Foundation

// The value types the screens use, made from the stored records.

extension StoredItem {
  var libraryItem: LibraryItem {
    LibraryItem(
      id: id, title: title, slug: slug.isEmpty ? id : slug, url: url, folder: folder,
      pageType: kind == "video" ? "VIDEO" : kind == "pdf" ? "FILE" : "ARTICLE", contentReader: "WEB", author: author,
      image: image, headerImage: headerImage, description: summary, siteName: siteName,
      siteIcon: siteIcon, subscription: subscriptionKey, originalArticleUrl: originalURL ?? url,
      state: state, createdAt: createdAt, savedAt: savedAt, publishedAt: publishedAt, readAt: readAt,
      seenAt: seenAt, readingProgressPercent: progressPercent, readingProgressAnchorIndex: progressAnchorIndex,
      youtubeMadeForKids: nil, youtubeEmbeddable: nil, youtubeAvailable: nil,
      wordsCount: wordsCount, highlightsCount: highlights?.count ?? 0
    )
  }

  /// `channelCollections` maps a subscription's search key to its Watch collection.
  func record(channelCollections: [String: String]) -> LibraryRecord {
    LibraryRecord(
      id: id, kind: kind, folder: folder, state: state, title: title, description: summary,
      author: author, siteName: siteName, url: originalURL ?? url, subscriptionKey: subscriptionKey,
      collectionId: collectionId, subscriptionCollectionId: subscriptionKey.flatMap { channelCollections[$0] },
      isShort: isShort, savedAt: savedAt, publishedAt: publishedAt, readAt: readAt, updatedAt: updatedAt,
      createdAt: createdAt, seenAt: seenAt, progressPercent: progressPercent
    )
  }

  /// Marks the item changed, so CloudKit's newest copy wins and `sort:updated` sees it.
  func touch() { updatedAt = .now }
}

extension StoredSubscription {
  /// Feed items record their feed by address and newsletter items by name.
  var searchKey: String { type == "RSS" ? (url ?? name) : name }

  var subscription: Subscription {
    Subscription(
      id: id, name: name, type: type, url: url, icon: icon, status: status, collectionId: collectionId,
      hideShortVideos: hideShortVideos, youtubeImported: false, youtubeManualFollow: true,
      youtubeExcluded: false, lastFetchedAt: lastFetchedAt)
  }
}

extension StoredHighlight {
  /// The JSON the web reader uses for a highlight.
  var readerJSON: [String: Any] {
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let created = iso.string(from: createdAt ?? .now)
    return [
      "id": id, "type": type, "shortId": shortId ?? String(id.prefix(8)), "quote": quote ?? NSNull(),
      "prefix": prefix ?? NSNull(), "suffix": suffix ?? NSNull(), "patch": patch ?? NSNull(),
      "html": html ?? NSNull(), "color": color ?? NSNull(), "annotation": annotation ?? NSNull(),
      "createdByMe": true, "createdAt": created, "updatedAt": iso.string(from: updatedAt ?? createdAt ?? .now),
      "sharedAt": NSNull(), "highlightPositionPercent": positionPercent,
      "highlightPositionAnchorIndex": anchorIndex, "labels": [Any](),
    ]
  }

  var highlight: Highlight {
    Highlight(id: id, type: type, quote: quote, annotation: annotation, color: color,
              createdAt: createdAt ?? .now, libraryItem: item?.libraryItem)
  }
}

extension StoredCollection {
  var watchCollection: WatchCollection { WatchCollection(id: id, name: name, color: color) }
}
