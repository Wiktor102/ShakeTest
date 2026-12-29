const $ = selector => document.querySelector(selector);
const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');

function navigation() {
  const menu = $('.menu');
  const header = $('header');
  function toggle(open) {
    header.classList.toggle('open', open);
    menu.setAttribute('aria-expanded', open);
  }
  document.addEventListener('click', event => {
    const open = menu.contains(event.target) && !header.classList.contains('open');
    toggle(open);
    if (open) $('nav a').focus();
  });
  document.addEventListener('keydown', event => {
    if (event.key === 'Escape' && header.classList.contains('open')) {
      toggle(false);
      menu.focus();
    }
  });
  header.addEventListener('focusout', event => {
    if (event.relatedTarget && !header.contains(event.relatedTarget)) toggle(false);
  });
}

function revealAnswer() {
  // A closed answer can't be scrolled to, so open the one a link points at.
  const reveal = () => { if (location.hash === '#virtualbox') $('#virtualbox').open = true; };
  addEventListener('hashchange', reveal);
  $('a[href="#virtualbox"]').addEventListener('click', () => { $('#virtualbox').open = true; });
  reveal();
}

function testBench() {
  const rig = $('.rig');
  const wave = $('#waveform');
  // Increase the amplitude near each edge of the monitor.
  function draw(phase) {
    let path = 'M0 150';
    for (let x = 1; x <= 1000; x += 2) {
      const distance = Math.min(Math.abs(x - 231), Math.abs(x - 737));
      const height = (7 + 108 * Math.exp(-((distance / 97) ** 2))) * Math.min(x / 60, 1);
      const y = 150 + height * Math.sin(x / 8.6 + phase);
      path += 'L' + x + ' ' + y.toFixed(1);
    }
    wave.setAttribute('d', path);
  }
  draw(0);
  let stop;
  function shake() {
    if (rig.classList.contains('shaking')) return;
    if (reducedMotion.matches) {
      rig.classList.toggle('complete');
      return;
    }
    clearTimeout(stop);
    rig.classList.remove('complete');
    rig.classList.add('shaking');
    const start = performance.now();
    function frame(time) {
      const progress = Math.min(1, (time - start) / 840);
      draw(progress * Math.PI * 6);
      if (progress < 1) return requestAnimationFrame(frame);
      rig.classList.remove('shaking');
      rig.classList.add('complete');
      stop = setTimeout(() => rig.classList.remove('complete'), 2100);
    }
    requestAnimationFrame(frame);
  }
  rig.addEventListener('click', shake);
  if (!reducedMotion.matches) {
    setTimeout(() => {
      const bounds = rig.getBoundingClientRect();
      if (!document.hidden && !location.hash && bounds.top >= 0 && bounds.top < innerHeight &&
          !rig.classList.contains('complete') && !reducedMotion.matches) shake();
    }, 1250);
  }
}

// The bench rattles when the app fails.
function demo() {
  const bench = $('.bench');
  const slides = $('.slides');
  const figures = [...slides.children];
  const steps = [...document.querySelectorAll('.run li')];
  const play = $('#playback');
  const failure = 3;
  let current, timer, stop;
  function shake() {
    clearTimeout(stop);
    bench.classList.remove('shaking');
    bench.offsetWidth; // restarts the animation
    bench.classList.add('shaking');
    stop = setTimeout(() => bench.classList.remove('shaking'), 840);
  }
  // Reserve room for the longest description.
  const list = $('.run ol');
  const texts = [...list.querySelectorAll('.more p')];
  const measure = () => {
    list.style.setProperty('--tall', Math.max(...texts.map(p => p.offsetHeight)) + 'px');
    list.style.setProperty('--rows', steps.reduce((sum, item) => sum + item.firstElementChild.offsetHeight, 2) + 'px');
  };
  measure();
  const sizes = new ResizeObserver(measure);
  texts.forEach(p => sizes.observe(p));
  function show(step) {
    current = step;
    slides.dataset.step = step;
    figures.forEach((figure, i) => figure.classList.toggle('on', i === step));
    steps.forEach((item, i) => {
      item.classList.toggle('on', i === step);
      item.firstElementChild.setAttribute('aria-expanded', i === step);
    });
    bench.classList.toggle('fails', step === failure);
  }
  function pause() {
    clearInterval(timer);
    timer = null;
    play.innerHTML = '<svg class="icon" viewBox="0 0 24 24" aria-hidden="true"><use href="#play"/></svg><span>Play the test</span>';
  }
  function start() {
    pause();
    play.innerHTML = '<svg class="icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M8 5v14m8-14v14" stroke-width="4"/></svg><span>Pause</span>';
    show(0);
    timer = setInterval(() => {
      show(current + 1);
      if (current === failure) shake();
      if (current === figures.length - 1) pause();
    }, 4200);
  }
  play.addEventListener('click', () => timer ? pause() : start());
  $('#watch').addEventListener('click', start);
  steps.forEach((item, i) => item.firstElementChild.addEventListener('click', () => {
    pause();
    show(i);
    if (i === failure) shake();
  }));
  document.addEventListener('visibilitychange', () => { if (document.hidden) pause(); });
  // Open on the failure, and rattle the first time it comes into view.
  show(failure);
  pause();
  new IntersectionObserver((entries, observer) => {
    if (!entries.some(entry => entry.isIntersecting)) return;
    observer.disconnect();
    if (current === failure) shake();
  }, { threshold: .6 }).observe($('.monitor'));
}

function copyButtons() {
  document.querySelectorAll('pre, blockquote').forEach(block => {
    // A select gives the chosen word. The copy button's own value is empty.
    const text = () => [...block.childNodes].map(node => node.value ?? node.textContent).join('');
    const button = document.createElement('button');
    button.type = 'button';
    button.className = 'copy';
    button.setAttribute('aria-label', block.matches('pre') ? 'Copy command' : 'Copy prompt');
    button.innerHTML = '<svg class="icon" viewBox="0 0 24 24" aria-hidden="true"><use href="#copy"/></svg>';
    block.append(button);
    let reset;
    button.addEventListener('click', async () => {
      clearTimeout(reset);
      const icon = button.querySelector('use');
      try {
        await navigator.clipboard.writeText(text());
        button.dataset.status = 'Copied';
        icon.setAttribute('href', '#check');
      } catch {
        const range = document.createRange();
        range.selectNodeContents(block);
        const selection = window.getSelection();
        selection.removeAllRanges();
        selection.addRange(range);
        button.dataset.status = 'Select Copy';
      }
      reset = setTimeout(() => {
        delete button.dataset.status;
        icon.setAttribute('href', '#copy');
      }, 2000);
    });
  });
}

navigation();
if ($('.hero')) {
  revealAnswer();
  testBench();
  demo();
  questions();
}
copyButtons();
document.body.classList.add('interactive');

// Keep room for the longest answer, so opening one doesn't push the page down.
function questions() {
  const box = $('.answers');
  const all = [...box.children];
  let width;
  function measure() {
    if (box.offsetWidth === width) return;
    width = box.offsetWidth;
    const open = all.map(item => item.open);
    box.classList.add('measuring');
    all.forEach(item => { item.removeAttribute('name'); item.open = true; });
    const tallest = Math.max(...all.map(item => item.lastElementChild.offsetHeight));
    const titles = all.reduce((sum, item) => sum + item.firstElementChild.offsetHeight, 2);
    all.forEach((item, i) => { item.open = open[i]; item.setAttribute('name', 'faq'); });
    box.style.height = titles + tallest + 'px';
    box.offsetWidth; // applies the change before transitions come back
    box.classList.remove('measuring');
  }
  new ResizeObserver(measure).observe(box);
  document.fonts.ready.then(() => { width = 0; measure(); });
}
