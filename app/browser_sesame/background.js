// 小蛛炸网页: the link to the macOS desk pet (docs/browser-blast-protocol.md).
// The pet asks for a target; this finds the focused window's active tab, has
// the page pick an element, screenshots the viewport for the debris and
// answers with the element's centre on screen. When the pet fires, the shot
// is passed on to that tab.

const PET_URL = 'ws://127.0.0.1:47821/';
// Traffic keeps the service worker alive while linked (Chrome 116+).
const PING_MS = 20000;
const RETRY_ALARM = 'reconnect';

let socket = null;
let pingTimer = null;
const aims = new Map(); // aim id -> tab id
// Where each window's viewport sits inside it (screen points from the
// window's top left), measured by its pages from mouse events.
const offsets = new Map(); // window id -> {left, top}

function connect() {
  if (socket) return;
  let ws;
  try {
    ws = new WebSocket(PET_URL);
  } catch {
    return;
  }
  socket = ws;
  ws.onopen = () => {
    send({ type: 'hello' });
    setConnected(true);
    pingTimer = setInterval(() => send({ type: 'ping' }), PING_MS);
  };
  ws.onmessage = (event) => {
    let message;
    try {
      message = JSON.parse(event.data);
    } catch {
      return;
    }
    handle(message);
  };
  // An error is always followed by close.
  ws.onclose = () => {
    clearInterval(pingTimer);
    if (socket === ws) socket = null;
    setConnected(false);
  };
}

function send(message) {
  if (socket && socket.readyState === WebSocket.OPEN) socket.send(JSON.stringify({ v: 1, ...message }));
}

function setConnected(connected) {
  chrome.storage.session.set({ connected });
}

function handle(message) {
  switch (message.type) {
    case 'aim':
      aim(message.id);
      break;
    case 'fire':
    case 'cancel': {
      const tabId = aims.get(message.id);
      if (tabId === undefined) return;
      aims.delete(message.id);
      toTab(tabId, message).catch(() => {});
      break;
    }
    default:
      break;
  }
}

async function aim(id) {
  // The outcome is kept for the popup, to tell why nothing was hit.
  const reply = (target, result) => {
    send({ type: 'target', id, ...target });
    chrome.storage.session.set({ lastAim: { at: Date.now(), result } });
  };
  try {
    // Only a browser the user is looking at: focused means it is the active app.
    const win = await chrome.windows.getLastFocused({ windowTypes: ['normal'] });
    if (!win || !win.focused || win.state === 'minimized') return reply({}, '浏览器不在前台');
    const [tab] = await chrome.tabs.query({ active: true, windowId: win.id });
    if (!tab || !/^https?:/.test(tab.url || '')) return reply({}, '不是普通网页');
    const zoom = await chrome.tabs.getZoom(tab.id);
    const target = await toTab(tab.id, { type: 'aim', id, zoom, offset: offsets.get(win.id) }, true);
    if (!target) return reply({}, '没找到目标');
    // Before the crosshair is drawn, so the debris shows the page as it was.
    let shot = null;
    try {
      shot = await chrome.tabs.captureVisibleTab(win.id, { format: 'jpeg', quality: 88 });
    } catch {
      // Debris falls back to flinging the element itself.
    }
    await toTab(tab.id, { type: 'lock', id, shot });
    for (const old of aims.keys()) if (aims.size > 8) aims.delete(old);
    aims.set(id, tab.id);
    reply({ x: Math.round(target.x), y: Math.round(target.y) }, `开炮（定位：${target.source}）`);
  } catch (error) {
    reply({}, `出错：${error && error.message ? error.message : error}`);
  }
}

// Tabs opened before the extension was installed have no content script yet.
async function toTab(tabId, message, inject = false) {
  try {
    return await chrome.tabs.sendMessage(tabId, message);
  } catch (error) {
    if (!inject) throw error;
    await chrome.scripting.executeScript({ target: { tabId }, files: ['content.js'] });
    return chrome.tabs.sendMessage(tabId, message);
  }
}

chrome.runtime.onMessage.addListener((message, sender) => {
  if (message.type !== 'pointer' || !sender.tab) return;
  const { id: tabId, windowId } = sender.tab;
  chrome.tabs.getZoom(tabId).then((zoom) => {
    offsets.set(windowId, {
      left: message.screenX - message.clientX * zoom - message.windowX,
      top: message.screenY - message.clientY * zoom - message.windowY,
    });
  }, () => {});
});
chrome.windows.onRemoved.addListener((windowId) => offsets.delete(windowId));

// An idle service worker is stopped, so retries are woken by an alarm.
chrome.alarms.create(RETRY_ALARM, { periodInMinutes: 0.5 });
chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === RETRY_ALARM) connect();
});
chrome.runtime.onStartup.addListener(connect);
chrome.runtime.onInstalled.addListener(connect);
setConnected(false);
connect();
