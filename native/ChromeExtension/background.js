// Stash for Chrome: the toolbar button saves the page you're on, and "Save link to Stash" in a
// link's right-click menu saves that link. Both go to Stash's native helper (inside Stash.app),
// which leaves them for the app; YouTube links land in Watch. Pages are only read when you click.

const HOST = "com.nigeldunckley.stash";
// Chrome allows big messages to a native host, but very large pages are left for Stash to load.
const MAX_HTML = 8 * 1024 * 1024;

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.create({ id: "stash-save-link", title: "Save link to Stash", contexts: ["link"] });
});

async function pageOf(tabId) {
  const [result] = await chrome.scripting.executeScript({
    target: { tabId },
    func: () => {
      let html = "";
      try { html = document.documentElement.outerHTML; } catch (e) {}
      return { url: document.URL, title: document.title, html };
    },
  });
  return result && result.result;
}

function sendToStash(save) {
  return new Promise((resolve) => {
    chrome.runtime.sendNativeMessage(HOST, { type: "save", ...save }, (reply) => {
      if (chrome.runtime.lastError || !reply) {
        console.warn("Stash helper unavailable:", chrome.runtime.lastError ? chrome.runtime.lastError.message : "no reply");
        resolve({ saved: false, noHost: true, error: chrome.runtime.lastError && chrome.runtime.lastError.message });
      } else {
        resolve(reply);
      }
    });
  });
}

// Without the helper connected, Stash's own link saves the address (no page HTML). Chrome asks
// once whether to open Stash; the page you're on stays where it is.
async function saveThroughApp(tabId, url) {
  // Chrome's "Open Stash?" prompt can still be cancelled, so this isn't a confirmed save.
  await chrome.tabs.update(tabId, { url: "stash://save?url=" + encodeURIComponent(url) });
  return { saved: false, opening: true };
}

// state: "saved" (the helper confirmed it), "opening" (handed to Stash, not confirmed) or "error".
async function show(tabId, text, state) {
  const ok = state === "saved";
  await chrome.action.setBadgeBackgroundColor({ tabId, color: ok ? "#FF4F00" : "#71717A" });
  await chrome.action.setBadgeText({ tabId, text: ok ? "✓" : state === "opening" ? "…" : "!" });
  await chrome.action.setTitle({ tabId, title: text });
  setTimeout(() => {
    chrome.action.setBadgeText({ tabId, text: "" });
    chrome.action.setTitle({ tabId, title: "Save to Stash" });
  }, 3000);
  try {
    await chrome.scripting.executeScript({
      target: { tabId },
      args: [text, state],
      func: (text, state) => {
        const ok = state === "saved";
        document.getElementById("__stash_saved")?.remove();
        const box = document.createElement("div");
        box.id = "__stash_saved";
        box.setAttribute("role", "status");
        box.textContent = text;
        Object.assign(box.style, {
          position: "fixed", top: "16px", right: "16px", zIndex: "2147483647", maxWidth: "320px",
          padding: "10px 14px", borderRadius: "10px", background: "#09090B", color: "#FAFAFA",
          font: "500 14px -apple-system, system-ui, sans-serif", boxShadow: "0 6px 24px rgba(0,0,0,.25)",
          borderLeft: "4px solid " + (ok ? "#FF4F00" : state === "opening" ? "#52525B" : "#A1A1AA"),
        });
        document.documentElement.appendChild(box);
        setTimeout(() => box.remove(), ok ? 2200 : 6000);
      },
    });
  } catch (e) {
    // Chrome's own pages can't be scripted; the badge still shows.
  }
}

function isVideo(url) {
  try {
    const u = new URL(url);
    const host = u.hostname.replace(/^www\.|^m\.|^music\./, "");
    return host === "youtu.be" || (host === "youtube.com" && (u.searchParams.has("v") || /^\/(shorts|embed|live)\//.test(u.pathname)));
  } catch (e) { return false; }
}

async function save(tabId, save) {
  if (!/^https?:/.test(save.url || "")) {
    await show(tabId, "Stash saves web pages only.", "error");
    return;
  }
  if ((save.html || "").length > MAX_HTML) save.html = "";
  let reply = await sendToStash(save);
  if (!reply.saved && reply.noHost) reply = await saveThroughApp(tabId, save.url);
  if (reply.saved) {
    await show(tabId, reply.video ?? isVideo(save.url) ? "Saved to Stash › Watch" : "Saved to Stash", "saved");
  } else if (reply.opening) {
    await show(tabId, "Opening Stash to save this link (address only: connect this browser in Stash's Settings › Browsers to save pages as you see them)", "opening");
  } else {
    await show(tabId, reply.error || "Stash couldn't save this page.", "error");
  }
}

chrome.action.onClicked.addListener(async (tab) => {
  let page = { url: tab.url, title: tab.title, html: "" };
  try { page = (await pageOf(tab.id)) || page; } catch (e) {}
  await save(tab.id, page);
});

chrome.contextMenus.onClicked.addListener(async (info, tab) => {
  if (info.menuItemId !== "stash-save-link" || !info.linkUrl) return;
  await save(tab.id, { url: info.linkUrl, title: info.selectionText || "", html: "" });
});
