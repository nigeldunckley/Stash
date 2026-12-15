import Foundation

// Recognising a PDF download and keeping your place in one, with small inline samples.
private struct Failure: Error, CustomStringConvertible { let description: String }
private func check(_ value: Bool, _ message: String) throws { if !value { throw Failure(description: message) } }

@main struct PDFRegression {
  static func main() throws {
    try check(PDFStore.isPDF(Data("%PDF-1.7\n%âãÏÓ".utf8)), "a PDF header")
    try check(PDFStore.isPDF(Data("\r\n\r\n%PDF-1.4".utf8)), "a few bytes before the header")
    try check(!PDFStore.isPDF(Data("<html><body>Not found</body></html>".utf8)), "an HTML error page is not a PDF")
    try check(!PDFStore.isPDF(Data()), "an empty file is not a PDF")

    try check(PDFProgress.percent(page: 0, count: 12) == 0, "first page is 0%")
    try check(PDFProgress.percent(page: 11, count: 12) == 100, "last page is 100%")
    try check(PDFProgress.percent(page: 5, count: 11) == 50, "halfway")
    try check(PDFProgress.percent(page: 3, count: 1) == 100 && PDFProgress.percent(page: 0, count: 1) == 0, "one page")
    try check(PDFProgress.percent(page: 99, count: 12) == 100 && PDFProgress.percent(page: -4, count: 12) == 0, "out of range pages are clamped")

    try check(PDFProgress.page(anchor: nil, count: 12) == 0, "no anchor opens on the first page")
    try check(PDFProgress.page(anchor: 7, count: 12) == 7, "the saved page")
    try check(PDFProgress.page(anchor: 40, count: 12) == 11, "a shorter file reopens on its last page")
    try check(PDFProgress.page(anchor: 3, count: 0) == 0, "an empty document")
    print("PASS: PDF recognition and page progress")
  }
}
