// Link status, the last shot, and putting the current page back together.
const status = document.getElementById('status');

function showConnected(connected) {
  status.classList.toggle('on', Boolean(connected));
  status.lastElementChild.textContent = connected ? '小蛛已连接' : '小蛛未连接';
}

const last = document.getElementById('last');

// The pet's last request for a target and what came of it.
function showLastAim(lastAim) {
  if (!lastAim) return;
  const time = new Date(lastAim.at).toLocaleTimeString('zh-CN', { hour12: false });
  last.textContent = `上次 ${time}：${lastAim.result}`;
}

chrome.storage.session.get(['connected', 'lastAim']).then(({ connected, lastAim }) => {
  showConnected(connected);
  showLastAim(lastAim);
});
chrome.storage.onChanged.addListener((changes, area) => {
  if (area !== 'session') return;
  if (changes.connected) showConnected(changes.connected.newValue);
  if (changes.lastAim) showLastAim(changes.lastAim.newValue);
});

document.getElementById('restore').addEventListener('click', async () => {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (tab) chrome.tabs.sendMessage(tab.id, { type: 'restore' }).catch(() => {});
  window.close();
});
