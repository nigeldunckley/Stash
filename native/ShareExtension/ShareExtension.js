// Safari on iPhone and iPad runs this in the page before the Share sheet opens, so Stash gets
// the page as you see it (signed in, past a paywall you've paid for) along with its address.
var ShareExtension = function () {};

ShareExtension.prototype = {
  run: function (args) {
    var html = "";
    try { html = document.documentElement.outerHTML; } catch (e) {}
    // Very large pages are left for the app to load itself.
    if (html.length > 8 * 1024 * 1024) { html = ""; }
    args.completionFunction({ url: document.URL, title: document.title, html: html });
  },
  finalize: function () {}
};

var ExtensionPreprocessingJS = new ShareExtension();
