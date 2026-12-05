/**
 * Generates lightweight synthesized WAV sound effects for Age of Realms.
 * 100% original procedural PCM 16-bit mono 22050 Hz SFX — zero external licenses.
 */
const fs = require('fs');
const path = require('path');

const OUT_DIR = path.join(__dirname, '..', 'app', 'assets', 'audio');
fs.mkdirSync(OUT_DIR, { recursive: true });

const SAMPLE_RATE = 22050;

function writeWav(filename, samples) {
  const numSamples = samples.length;
  const buffer = Buffer.alloc(44 + numSamples * 2);
  buffer.write('RIFF', 0);
  buffer.writeUInt32LE(36 + numSamples * 2, 4);
  buffer.write('WAVE', 8);
  buffer.write('fmt ', 12);
  buffer.writeUInt32LE(16, 16);
  buffer.writeUInt16LE(1, 20); // PCM
  buffer.writeUInt16LE(1, 22); // mono
  buffer.writeUInt32LE(SAMPLE_RATE, 24);
  buffer.writeUInt32LE(SAMPLE_RATE * 2, 28);
  buffer.writeUInt16LE(2, 32);
  buffer.writeUInt16LE(16, 34);
  buffer.write('data', 36);
  buffer.writeUInt32LE(numSamples * 2, 40);
  for (let i = 0; i < numSamples; i++) {
    const clamped = Math.max(-1, Math.min(1, samples[i]));
    buffer.writeInt16LE(Math.round(clamped * 32767), 44 + i * 2);
  }
  fs.writeFileSync(path.join(OUT_DIR, filename), buffer);
}

function makeSamples(durationSec, fn) {
  const len = Math.floor(SAMPLE_RATE * durationSec);
  const out = new Float32Array(len);
  for (let i = 0; i < len; i++) {
    const t = i / SAMPLE_RATE;
    out[i] = fn(t, durationSec, i);
  }
  return out;
}

function noise(i) {
  let x = (i * 1103515245 + 12345) & 0x7fffffff;
  return (x / 0x3fffffff) - 1;
}

// 1. UI Click (wooden medieval button click)
writeWav('ui_click.wav', makeSamples(0.08, (t, d, i) => {
  const env = Math.exp(-t * 55);
  return env * (0.5 * Math.sin(2 * Math.PI * (520 - t * 1800) * t) + 0.25 * noise(i));
}));

// 2. Command Ack (crisp horn/shield chime)
writeWav('cmd_order.wav', makeSamples(0.14, (t) => {
  const env = Math.exp(-t * 22);
  return env * 0.45 * (Math.sin(2 * Math.PI * 440 * t) + 0.5 * Math.sin(2 * Math.PI * 660 * t));
}));

// 3. Wood Chop (dull woody thwack)
writeWav('chop.wav', makeSamples(0.12, (t, d, i) => {
  const env = Math.exp(-t * 42);
  return env * (0.6 * Math.sin(2 * Math.PI * (190 - t * 600) * t) + 0.35 * noise(i));
}));

// 4. Gold Mine (metallic pickaxe clink)
writeWav('mine.wav', makeSamples(0.22, (t, d, i) => {
  const env = Math.exp(-t * 18);
  const ping = Math.sin(2 * Math.PI * 2180 * t) + 0.6 * Math.sin(2 * Math.PI * 3420 * t);
  return env * (0.4 * ping + 0.15 * Math.exp(-t * 80) * noise(i));
}));

// 5. Sword Clash
writeWav('sword.wav', makeSamples(0.20, (t, d, i) => {
  const env = Math.exp(-t * 16);
  const clang = Math.sin(2 * Math.PI * 1450 * t) + 0.7 * Math.sin(2 * Math.PI * 2310 * t) + 0.5 * Math.sin(2 * Math.PI * 3180 * t);
  return env * (0.32 * clang + 0.3 * Math.exp(-t * 35) * noise(i));
}));

// 6. Arrow Loose (bow twang + whoosh)
writeWav('arrow.wav', makeSamples(0.16, (t, d, i) => {
  const env = Math.exp(-t * 24);
  const twang = Math.sin(2 * Math.PI * (260 + t * 280) * t);
  return env * (0.35 * twang + 0.35 * noise(i) * Math.min(1, t * 40));
}));

// 7. Build Complete (hammer + triumphant fifth chord)
writeWav('build_done.wav', makeSamples(0.45, (t) => {
  const env = Math.exp(-t * 6.5);
  const f1 = Math.sin(2 * Math.PI * 392 * t);
  const f2 = Math.sin(2 * Math.PI * 587.33 * t);
  const f3 = Math.sin(2 * Math.PI * 783.99 * t);
  return env * 0.28 * (f1 + 0.7 * f2 + 0.45 * f3);
}));

// 8. Battle Horn (match start / mythic spawn)
writeWav('horn.wav', makeSamples(0.95, (t) => {
  const attack = Math.min(1, t / 0.12);
  const release = t > 0.65 ? Math.max(0, 1 - (t - 0.65) / 0.30) : 1;
  const env = attack * release;
  const freq = 146.83 * (1 + 0.008 * Math.sin(2 * Math.PI * 5 * t));
  const brass = Math.sin(2 * Math.PI * freq * t)
    + 0.65 * Math.sin(2 * Math.PI * freq * 2 * t)
    + 0.4 * Math.sin(2 * Math.PI * freq * 3 * t)
    + 0.2 * Math.sin(2 * Math.PI * freq * 4 * t);
  return env * 0.26 * brass;
}));

// 9. Unit Trained (warm bell chime)
writeWav('train_done.wav', makeSamples(0.32, (t) => {
  const env = Math.exp(-t * 10);
  return env * 0.38 * (Math.sin(2 * Math.PI * 523.25 * t) + 0.55 * Math.sin(2 * Math.PI * 659.25 * t));
}));

// 10. Victory Fanfare
writeWav('victory.wav', makeSamples(1.2, (t) => {
  const notes = [261.63, 329.63, 392.0, 523.25];
  const idx = Math.min(notes.length - 1, Math.floor(t / 0.22));
  const localT = t - idx * 0.22;
  const freq = notes[idx];
  const env = Math.min(1, localT / 0.03) * Math.exp(-localT * (idx === 3 ? 2.5 : 5.5));
  return env * 0.32 * (Math.sin(2 * Math.PI * freq * t) + 0.5 * Math.sin(2 * Math.PI * freq * 2 * t));
}));

console.log('Generated 10 WAV SFX files in', OUT_DIR);
