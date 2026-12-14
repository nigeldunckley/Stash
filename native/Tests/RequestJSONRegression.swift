import Foundation

private struct TestFailure: Error {
  let message: String
}

@main struct RequestJSONRegression {
  static func main() async throws {
    let validInput: [String: Any] = [
      "id": "article", "readingProgressPercent": 100,
      "readingProgressTopPercent": 93, "readingProgressAnchorIndex": 12,
    ]
    let body: [String: Any] = ["action": "articleReadingProgress", "input": validInput]
    let data = try StashAPI.encodeRequestBody(body)
    let decoded = try JSONSerialization.jsonObject(with: data) as? NSDictionary
    guard decoded?.isEqual(to: body) == true else {
      throw TestFailure(message: "Valid request must survive encoding unchanged")
    }

    for invalid in [Double.nan, Double.infinity, -Double.infinity] {
      var input = validInput
      input["readingProgressAnchorIndex"] = invalid
      try rejectsInvalidJSON { _ = try StashAPI.encodeRequestBody(["input": input]) }
    }
    try rejectsInvalidJSON {
      _ = try StashAPI.encodeRequestBody(["nested": ["values": [Date()]]])
    }
    print("PASS: request JSON preserves valid values and rejects NaN, infinity and unsupported nested values without crashing")
  }

  private static func rejectsInvalidJSON(_ operation: () throws -> Void) throws {
    do {
      try operation()
    } catch StashError.server(let message) where message == "Stash couldn't prepare this request." {
      return
    }
    throw TestFailure(message: "Invalid JSON must produce a recoverable error")
  }
}
