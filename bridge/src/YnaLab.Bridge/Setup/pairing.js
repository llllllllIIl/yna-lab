// Counts the time down and looks every two seconds whether the page has to change: new code, phone paired, network back.
const main = document.querySelector('main');
const left = document.querySelector('time');
const notice = document.querySelector('.notice');
const end = performance.now() + main.dataset.seconds * 1000;
let misses = 0;

function countDown() {
  if (!left) return;
  const seconds = Math.max(0, Math.ceil((end - performance.now()) / 1000));
  left.textContent = `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`;
}

async function look() {
  try {
    const answer = await fetch('/pairing/state', { cache: 'no-store' });
    const state = await answer.json();
    if (state.stamp !== main.dataset.stamp) { location.replace('/pairing'); return; }
    misses = 0;
  } catch {
    misses++;
  }
  notice.hidden = misses < 3;
}

setInterval(countDown, 250);
setInterval(look, 2000);
