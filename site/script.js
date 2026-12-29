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
  function revealAnswer() {
    if (location.hash === '#virtualbox') $('#virtualbox').open = true;
  }
  window.addEventListener('hashchange', revealAnswer);
  $('a[href="#virtualbox"]').addEventListener('click', () => { $('#virtualbox').open = true; });
  revealAnswer();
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

function demo() {
  const slides = [...document.querySelectorAll('.slides figure')];
  const play = $('#playback');
  let current = 0;
  let timer;
  function show(index) {
    current = (index + slides.length) % slides.length;
    slides.forEach((slide, i) => { slide.hidden = i !== current; });
    $('.count').textContent = '0' + (current + 1) + ' / 0' + slides.length;
  }
  function pause() {
    clearInterval(timer);
    timer = null;
    play.setAttribute('aria-label', 'Play demo');
    play.innerHTML = '<svg class="icon" viewBox="0 0 24 24" aria-hidden="true"><use href="#play"/></svg>';
    $('.slides').setAttribute('aria-live', 'polite');
  }
  function start() {
    pause();
    if (current === slides.length - 1) show(0);
    $('.slides').setAttribute('aria-live', 'off');
    play.setAttribute('aria-label', 'Pause demo');
    play.innerHTML = '<svg class="icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M8 5v14m8-14v14" stroke-width="4"/></svg>';
    timer = setInterval(() => {
      show(current + 1);
      if (current === slides.length - 1) pause();
    }, 4700);
  }
  $('#watch').addEventListener('click', () => {
    show(0);
    start();
  });
  play.addEventListener('click', () => timer ? pause() : start());
  $('#previous').addEventListener('click', () => { pause(); show(current - 1); });
  $('#next').addEventListener('click', () => { pause(); show(current + 1); });
  document.addEventListener('visibilitychange', () => { if (document.hidden) pause(); });
  show(0);
  pause();
}

function copyButtons() {
  document.querySelectorAll('pre, blockquote').forEach(block => {
    const value = block.textContent;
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
        await navigator.clipboard.writeText(value);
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
testBench();
demo();
copyButtons();
document.body.classList.add('interactive');
