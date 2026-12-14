// The toolbar button: read the current page (activeTab only, so only when you click), hand its
// address and HTML to Stash's native handler, and show a short confirmation on the page.

async function pageOf(tabId) {
  const [result] = await browser.scripting.executeScript({
    target: { tabId },
    func: () => {
      let html = "";
      try { html = document.documentElement.outerHTML; } catch (e) {}
      if (html.length > 8 * 1024 * 1024) html = "";
      return { url: document.URL, title: document.title, html };
    },
  });
  return result && result.result;
}

async function confirm(tabId, text) {
  try {
    await browser.scripting.executeScript({
      target: { tabId },
      args: [text],
      func: (text) => {
        const old = document.getElementById("__stash_saved");
        if (old) old.remove();
        const box = document.createElement("div");
        box.id = "__stash_saved";
        box.textContent = text;
        box.setAttribute("role", "status");
        Object.assign(box.style, {
          position: "fixed", top: "16px", right: "16px", zIndex: "2147483647",
          padding: "10px 14px", borderRadius: "10px", background: "#09090B", color: "#FAFAFA",
          font: "500 14px -apple-system, system-ui, sans-serif", boxShadow: "0 6px 24px rgba(0,0,0,.25)",
          borderLeft: "4px solid #FF4F00",
        });
        document.documentElement.appendChild(box);
        setTimeout(() => box.remove(), 2200);
      },
    });
  } catch (e) {
    // Pages Safari won't script (its own pages) still get the badge.
  }
}

browser.action.onClicked.addListener(async (tab) => {
  let page = { url: tab.url, title: tab.title, html: "" };
  try {
    page = (await pageOf(tab.id)) || page;
  } catch (e) {}
  let reply = { saved: false };
  try {
    reply = await browser.runtime.sendNativeMessage("com.nigeldunckley.stash", { type: "save", ...page });
  } catch (e) {}
  const text = reply && reply.saved ? (reply.video ? "Saved to Stash › Watch" : "Saved to Stash") : "Stash couldn't save this page";
  await browser.action.setBadgeText({ tabId: tab.id, text: reply && reply.saved ? "✓" : "!" });
  setTimeout(() => browser.action.setBadgeText({ tabId: tab.id, text: "" }), 2500);
  await confirm(tab.id, text);
});
