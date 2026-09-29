// Comic thought bubble over the robot's head: animated dots while a thought
// is being generated, then the thought typed out, held, and faded. It sits
// on the side of the head away from the brain, with two small circles
// trailing down to the head. Styles live in index.html.

const CHAR_MS = 60;

export function createBubble(root, onDone) {
  const box = document.createElement('div');
  box.className = 'bubble';
  const text = document.createElement('div');
  text.className = 'bubble-text';
  box.appendChild(text);
  const dots = [7, 11].map((size) => {
    const dot = document.createElement('div');
    dot.className = 'bubble-dot';
    dot.style.width = dot.style.height = `${size}px`;
    root.appendChild(dot);
    return dot;
  });
  root.appendChild(box);

  let mode = 'hidden'; // hidden | thinking | text
  let full = '';
  let start = 0;
  let hold = 0;
  let typed = -1;

  function setVisible(visible) {
    for (const element of [box, ...dots]) element.classList.toggle('visible', visible);
  }

  function setThinking(on) {
    if (on && mode !== 'text') {
      mode = 'thinking';
      text.innerHTML = '<span class="bubble-wait"><i></i><i></i><i></i></span>';
      setVisible(true);
    } else if (!on && mode === 'thinking') {
      hide();
    }
  }

  function show(thought, holdMs) {
    mode = 'text';
    full = String(thought);
    start = performance.now();
    hold = holdMs || Math.max(6000, full.length * 250);
    typed = -1;
    text.textContent = '';
    setVisible(true);
  }

  function hide() {
    mode = 'hidden';
    setVisible(false);
  }

  // head: screen point of the top of the head; brainX: the brain's screen x.
  function update(head, brainX, width, now) {
    if (mode === 'hidden') return;
    if (mode === 'text') {
      const count = Math.min(full.length, Math.floor((now - start) / CHAR_MS));
      if (count !== typed) {
        typed = count;
        text.textContent = full.slice(0, count);
      }
      if (now - start > full.length * CHAR_MS + hold) {
        hide();
        onDone();
        return;
      }
    }
    const side = brainX > head.x ? -1 : 1;
    const bw = box.offsetWidth;
    const bh = box.offsetHeight;
    let left = side > 0 ? head.x - 12 : head.x + 12 - bw;
    left = Math.max(8, Math.min(width - 8 - bw, left));
    const top = Math.max(8, head.y - 48 - bh);
    box.style.transform = `translate(${left}px, ${top}px)`;
    dots[0].style.transform = `translate(${head.x + side * 6 - 3.5}px, ${head.y - 16}px)`;
    dots[1].style.transform = `translate(${head.x + side * 14 - 5.5}px, ${head.y - 34}px)`;
  }

  return { setThinking, show, hide, update };
}
