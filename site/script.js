// The test is one tall section. Its screen stays put while you scroll, and the scroll position picks the step.
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
const run = document.querySelector('.run');
const rig = run.querySelector('.rig');
const caps = [...rig.querySelectorAll('.cap')];
const figures = [...rig.querySelectorAll('.steps li')].map(li => li.querySelector('figure'));
const jump = rig.querySelector('.jump');
const buttons = [...jump.children];

// How long each step lasts, in screens of scrolling. Deleting gets more, because the fire follows the scroll.
const lengths = [.8, .9, .9, .9, 1.5, .8];
const total = lengths.reduce((a, b) => a + b);
const starts = lengths.map((_, i) => lengths.slice(0, i).reduce((a, b) => a + b, 0));
// Where the camera looks, in percent of the screenshot, and how close it is.
const cameras = [[50, 50, 1], [50, 50, 1.55], [50, 46.9, 1.5], [49.4, 43.6, 1.75], [49.4, 43.6, 1.75], [50, 46.9, 1.45]];
const phoneZoom = [1, 1.35, 1.12, 1.25, 1.25, 1.12];
const opening = [50, 56.5, 1.15];
const phone = matchMedia('(max-width: 820px)');

let shown;
function show(step, burnt) {
  const key = `${step} ${burnt} ${phone.matches}`;
  if (key === shown) return;
  shown = key;
  // Before the first step, the top of the page already shows the installer asking for permission.
  const picture = step < 0 ? 1 : step === 4 ? 3 : step;
  figures.forEach((f, i) => f?.classList.toggle('on', i === picture && !(step === 4 && burnt)));
  caps.forEach((c, i) => c.classList.toggle('on', i === Math.max(step, 0)));
  buttons.forEach((b, i) => i === step ? b.setAttribute('aria-current', 'step') : b.removeAttribute('aria-current'));
  rig.toggleAttribute('data-gone', step === 4 && burnt);
  const [x, y, zoom] = step < 0 && !phone.matches ? opening : cameras[Math.abs(step)];
  const z = phone.matches ? phoneZoom[Math.abs(step)] : zoom;
  rig.style.setProperty('--cx', x);
  rig.style.setProperty('--cy', y);
  rig.style.setProperty('--cz', z);
}

const fire = makeFire();
function update() {
  const top = run.getBoundingClientRect().top;
  const room = run.offsetHeight - innerHeight;
  const at = Math.min(Math.max(-top / room, 0), .9999) * total;
  let step = starts.findLastIndex(s => at >= s);
  const within = (at - starts[step]) / lengths[step];
  if (top > innerHeight * .12) step = -1;
  // The first and last bit of the delete step hold still.
  const heat = step === 4 ? Math.min(Math.max((within - .12) / .62, 0), 1) : 0;
  show(step, heat >= (reduced.matches ? .01 : 1));
  buttons.forEach((b, i) => b.style.setProperty('--f', i < step ? 1 : i === step ? Math.max(within, .02) : 0));
  rig.toggleAttribute('data-hot', heat > 0 && heat < 1);
  fire.set(reduced.matches ? 0 : heat);
}

let queued = false;
const queue = () => { if (!queued) { queued = true; requestAnimationFrame(() => { queued = false; update(); }); } };
addEventListener('scroll', queue, { passive: true });
addEventListener('resize', queue);
jump.hidden = false;
buttons.forEach((b, i) => b.addEventListener('click', () => {
  const y = scrollY + run.getBoundingClientRect().top;
  const into = i === 4 ? .02 : .3;
  scrollTo({ top: y + (starts[i] + lengths[i] * into) / total * (run.offsetHeight - innerHeight) });
}));
update();

// Burns the picture away from the bottom up, in flat colours. The page works the same without WebGL.
function makeFire() {
  const canvas = rig.querySelector('canvas');
  canvas.className = 'fire';
  rig.append(canvas); // above the pictures
  const gl = canvas.getContext('webgl', { premultipliedAlpha: true, antialias: false });
  if (!gl) return { set(p) { canvas.style.cssText = `background:#123c3c;clip-path:inset(${100 - p * 100}% 0 0)`; } };
  const shader = (type, source) => { const s = gl.createShader(type); gl.shaderSource(s, source); gl.compileShader(s); return s; };
  const program = gl.createProgram();
  gl.attachShader(program, shader(gl.VERTEX_SHADER, 'attribute vec2 a;void main(){gl_Position=vec4(a,0.,1.);}'));
  gl.attachShader(program, shader(gl.FRAGMENT_SHADER, `
    precision highp float; uniform vec2 r; uniform float p, t;
    float hash(vec2 v){ v = fract(v * vec2(123.34, 456.21)); v += dot(v, v + 45.32); return fract(v.x * v.y); }
    float noise(vec2 v){ vec2 i = floor(v), f = fract(v); f = f*f*(3.-2.*f);
      return mix(mix(hash(i), hash(i+vec2(1,0)), f.x), mix(hash(i+vec2(0,1)), hash(i+vec2(1,1)), f.x), f.y); }
    void main(){
      vec2 u = gl_FragCoord.xy / r, q = vec2(u.x * r.x / r.y, u.y);
      float n = noise(q*3.)*.34 + noise(q*7.+9.)*.2 + noise(q*17.)*.09;
      float lick = noise(vec2(q.x*9., q.y*5. - t*1.6));
      float d = u.y*.8 + abs(u.x-.5)*.3 + n + .34 - p*2.03;
      vec4 c = vec4(0.);
      if (d < .3) c = vec4(.047,.169,.173,1.) * .45;
      if (d < .17 + lick*.03) c = vec4(.047,.169,.173,1.);
      if (d < .11 + lick*.05) c = vec4(1.,.353,.122,1.);
      if (d < .07 + lick*.05) c = vec4(1.,.827,.302,1.);
      if (d < .02 + lick*.04) c = vec4(1.,.965,.863,1.);
      if (d < 0.) c = vec4(.071,.235,.235,1.);
      gl_FragColor = c;
    }`));
  gl.linkProgram(program);
  gl.useProgram(program);
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
  gl.enableVertexAttribArray(0);
  gl.bindAttribLocation(program, 0, 'a');
  gl.vertexAttribPointer(gl.getAttribLocation(program, 'a'), 2, gl.FLOAT, false, 0, 0);
  const at = name => gl.getUniformLocation(program, name);
  const [r, p, t] = [at('r'), at('p'), at('t')];
  let heat = 0, frame;
  function draw(now) {
    const scale = Math.min(devicePixelRatio, 1.5);
    const w = Math.round(canvas.clientWidth * scale), h = Math.round(canvas.clientHeight * scale);
    if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; gl.viewport(0, 0, w, h); }
    gl.uniform2f(r, w, h); gl.uniform1f(p, heat); gl.uniform1f(t, now / 1000 % 1000);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    // Keep flickering only while something is on fire.
    frame = heat > 0 && heat < 1 ? requestAnimationFrame(draw) : undefined;
  }
  // Once everything has burned, the empty bay behind the canvas takes over.
  return { set(value) { heat = value; canvas.style.visibility = value > 0 && value < 1 ? 'visible' : 'hidden'; if (!frame && value > 0 && value < 1) frame = requestAnimationFrame(draw); } };
}

// The list of controls, and the box around the one you point at.
const rows = [...document.querySelectorAll('.tree button')];
const box = document.querySelector('.box');
function point(row) {
  const [x, y, w, h] = row.dataset.b.split(' ');
  for (const [name, value] of [['--x', x], ['--y', y], ['--bw', w], ['--bh', h]]) box.style.setProperty(name, value);
  rows.forEach(r => r.classList.toggle('on', r === row));
}
rows.forEach(row => ['pointerenter', 'focus', 'click'].forEach(type => row.addEventListener(type, () => point(row))));
point(rows.at(-1));

if (navigator.clipboard) document.querySelectorAll('.cols ol pre').forEach(pre => {
  const text = pre.textContent;
  if (text.includes('<')) return; // still has a blank to fill in
  const button = Object.assign(document.createElement('button'), { type: 'button', className: 'copy', textContent: 'Copy' });
  button.addEventListener('click', async () => {
    try { await navigator.clipboard.writeText(text); button.textContent = 'Copied'; } catch { button.textContent = 'Press Ctrl+C'; getSelection().selectAllChildren(pre.querySelector('code')); }
    setTimeout(() => button.textContent = 'Copy', 1600);
  });
  pre.append(button);
});
