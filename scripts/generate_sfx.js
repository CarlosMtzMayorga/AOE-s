/**
 * Generates lightweight synthesized WAV sound effects AND looping Mediterranean/Mythic
 * Age-of-Empires style background music tracks for Age of Realms.
 * 100% original procedural PCM 16-bit mono 22050 Hz — zero external licenses.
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

function midiToFreq(m) {
  return 440 * Math.pow(2, (m - 69) / 12);
}

// ==================== SFX ====================

writeWav('ui_click.wav', makeSamples(0.08, (t, d, i) => {
  const env = Math.exp(-t * 55);
  return env * (0.5 * Math.sin(2 * Math.PI * (520 - t * 1800) * t) + 0.25 * noise(i));
}));

writeWav('cmd_order.wav', makeSamples(0.14, (t) => {
  const env = Math.exp(-t * 22);
  return env * 0.45 * (Math.sin(2 * Math.PI * 440 * t) + 0.5 * Math.sin(2 * Math.PI * 660 * t));
}));

writeWav('chop.wav', makeSamples(0.12, (t, d, i) => {
  const env = Math.exp(-t * 42);
  return env * (0.6 * Math.sin(2 * Math.PI * (190 - t * 600) * t) + 0.35 * noise(i));
}));

writeWav('mine.wav', makeSamples(0.22, (t, d, i) => {
  const env = Math.exp(-t * 18);
  const ping = Math.sin(2 * Math.PI * 2180 * t) + 0.6 * Math.sin(2 * Math.PI * 3420 * t);
  return env * (0.4 * ping + 0.15 * Math.exp(-t * 80) * noise(i));
}));

writeWav('sword.wav', makeSamples(0.20, (t, d, i) => {
  const env = Math.exp(-t * 16);
  const clang = Math.sin(2 * Math.PI * 1450 * t) + 0.7 * Math.sin(2 * Math.PI * 2310 * t) + 0.5 * Math.sin(2 * Math.PI * 3180 * t);
  return env * (0.32 * clang + 0.3 * Math.exp(-t * 35) * noise(i));
}));

writeWav('arrow.wav', makeSamples(0.16, (t, d, i) => {
  const env = Math.exp(-t * 24);
  const twang = Math.sin(2 * Math.PI * (260 + t * 280) * t);
  return env * (0.35 * twang + 0.35 * noise(i) * Math.min(1, t * 40));
}));

writeWav('build_done.wav', makeSamples(0.45, (t) => {
  const env = Math.exp(-t * 6.5);
  const f1 = Math.sin(2 * Math.PI * 392 * t);
  const f2 = Math.sin(2 * Math.PI * 587.33 * t);
  const f3 = Math.sin(2 * Math.PI * 783.99 * t);
  return env * 0.28 * (f1 + 0.7 * f2 + 0.45 * f3);
}));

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

writeWav('train_done.wav', makeSamples(0.32, (t) => {
  const env = Math.exp(-t * 10);
  return env * 0.38 * (Math.sin(2 * Math.PI * 523.25 * t) + 0.55 * Math.sin(2 * Math.PI * 659.25 * t));
}));

writeWav('victory.wav', makeSamples(1.2, (t) => {
  const notes = [261.63, 329.63, 392.0, 523.25];
  const idx = Math.min(notes.length - 1, Math.floor(t / 0.22));
  const localT = t - idx * 0.22;
  const freq = notes[idx];
  const env = Math.min(1, localT / 0.03) * Math.exp(-localT * (idx === 3 ? 2.5 : 5.5));
  return env * 0.32 * (Math.sin(2 * Math.PI * freq * t) + 0.5 * Math.sin(2 * Math.PI * freq * 2 * t));
}));

// ==================== LOOPING MEDITERRANEAN / MYTHIC SOUNDTRACKS ====================

function addPluckNote(buf, startSec, durSec, midi, vol) {
  const freq = midiToFreq(midi);
  const start = Math.floor(startSec * SAMPLE_RATE);
  const len = Math.floor(durSec * SAMPLE_RATE);
  for (let i = 0; i < len; i++) {
    const idx = (start + i) % buf.length;
    const t = i / SAMPLE_RATE;
    const env = Math.min(1, t / 0.012) * Math.exp(-t * 3.8);
    // Warm medieval lute/harp timbre
    const sig = Math.sin(2 * Math.PI * freq * t)
      + 0.42 * Math.sin(2 * Math.PI * freq * 2 * t) * Math.exp(-t * 4)
      + 0.18 * Math.sin(2 * Math.PI * freq * 3 * t) * Math.exp(-t * 7);
    buf[idx] += sig * env * vol;
  }
}

function addFluteNote(buf, startSec, durSec, midi, vol) {
  const freq = midiToFreq(midi);
  const start = Math.floor(startSec * SAMPLE_RATE);
  const len = Math.floor(durSec * SAMPLE_RATE);
  for (let i = 0; i < len; i++) {
    const idx = (start + i) % buf.length;
    const t = i / SAMPLE_RATE;
    const atk = Math.min(1, t / 0.09);
    const rel = t > durSec - 0.14 ? Math.max(0, (durSec - t) / 0.14) : 1;
    const vib = 1 + 0.0045 * Math.sin(2 * Math.PI * 5.2 * t);
    const f = freq * vib;
    // Expressive Mediterranean wooden flute
    const sig = Math.sin(2 * Math.PI * f * t)
      + 0.22 * Math.sin(2 * Math.PI * f * 2 * t)
      + 0.05 * Math.sin(2 * Math.PI * f * 3 * t)
      + 0.025 * noise(i);
    buf[idx] += sig * atk * rel * vol;
  }
}

function addWarmStringsChord(buf, startSec, durSec, midis, vol) {
  const start = Math.floor(startSec * SAMPLE_RATE);
  const len = Math.floor(durSec * SAMPLE_RATE);
  for (let i = 0; i < len; i++) {
    const idx = (start + i) % buf.length;
    const t = i / SAMPLE_RATE;
    const atk = Math.min(1, t / 0.45);
    const rel = t > durSec - 0.55 ? Math.max(0, (durSec - t) / 0.55) : 1;
    let sum = 0;
    for (const m of midis) {
      const f = midiToFreq(m);
      sum += 0.65 * Math.sin(2 * Math.PI * f * t)
        + 0.25 * Math.sin(2 * Math.PI * f * 2 * t)
        + 0.10 * Math.sin(2 * Math.PI * f * 1.003 * t);
    }
    buf[idx] += (sum / midis.length) * atk * rel * vol;
  }
}

function addFrameDrum(buf, startSec, accent) {
  const start = Math.floor(startSec * SAMPLE_RATE);
  const len = Math.floor(0.24 * SAMPLE_RATE);
  const baseFreq = accent ? 88 : 138;
  const vol = accent ? 0.26 : 0.13;
  for (let i = 0; i < len; i++) {
    const idx = (start + i) % buf.length;
    const t = i / SAMPLE_RATE;
    const pitch = baseFreq * (1 + 0.55 * Math.exp(-t * 28));
    const env = Math.exp(-t * (accent ? 11 : 19));
    const skin = Math.sin(2 * Math.PI * pitch * t) + 0.18 * noise(i) * Math.exp(-t * 35);
    buf[idx] += skin * env * vol;
  }
}

function normalizeTrack(buf, peakTarget = 0.82) {
  let maxVal = 0.0001;
  for (let i = 0; i < buf.length; i++) {
    const a = Math.abs(buf[i]);
    if (a > maxVal) maxVal = a;
  }
  const scale = peakTarget / maxVal;
  for (let i = 0; i < buf.length; i++) {
    buf[i] *= scale;
  }
}

// 11. Menu Theme: Noble Golden-Hour Mediterranean Harp & Strings (D Dorian, 24s seamless loop)
{
  const bpm = 80;
  const beat = 60 / bpm; // 0.75s
  const totalBeats = 32; // 24.0s
  const buf = new Float32Array(Math.floor(totalBeats * beat * SAMPLE_RATE));

  // D Dorian progression: Dm - C - Bb - Am | Dm - F - G - Am
  const chords = [
    [50, 57, 62, 65], // Dm
    [48, 55, 60, 64], // C
    [46, 53, 58, 62], // Bb
    [45, 52, 57, 60], // Am
    [50, 57, 62, 65], // Dm
    [53, 60, 65, 69], // F
    [55, 62, 67, 71], // G (Dorian!)
    [45, 52, 57, 64], // A5/Am
  ];

  for (let bar = 0; bar < 8; bar++) {
    const barStart = bar * 4 * beat;
    const ch = chords[bar];
    addWarmStringsChord(buf, barStart, 4 * beat, ch, 0.22);

    // Gentle harp arpeggios
    const pattern = [0, 1, 2, 3, 2, 1, 3, 2];
    for (let step = 0; step < 8; step++) {
      addPluckNote(buf, barStart + step * 0.5 * beat, 1.4, ch[pattern[step]] + 12, 0.16);
    }
    addPluckNote(buf, barStart, 2.2, ch[0] - 12, 0.22);
  }

  // Sweeping noble flute melody
  const menuMelody = [
    [0, 1.5, 74], [1.5, 0.5, 76], [2, 1.5, 77], [3.5, 0.5, 76],
    [4, 2.0, 72], [6, 1.0, 74], [7, 1.0, 76],
    [8, 1.5, 74], [9.5, 0.5, 72], [10, 2.0, 70],
    [12, 2.5, 69], [15, 1.0, 72],
    [16, 1.5, 74], [17.5, 0.5, 77], [18, 1.5, 79], [19.5, 0.5, 77],
    [20, 2.0, 81], [22, 1.0, 79], [23, 1.0, 77],
    [24, 1.5, 79], [25.5, 0.5, 76], [26, 2.0, 74],
    [28, 3.0, 76], [31, 1.0, 74],
  ];
  for (const [bStart, bDur, midi] of menuMelody) {
    addFluteNote(buf, bStart * beat, bDur * beat, midi, 0.22);
  }

  normalizeTrack(buf, 0.78);
  writeWav('music_menu.wav', buf);
}

// 12. Battle / Gameplay Theme: Heroic AoE/AoM Rhythm + Lute + Dorian Flute + Frame Drums (28.8s seamless loop)
{
  const bpm = 100;
  const beat = 60 / bpm; // 0.6s
  const totalBeats = 48; // 28.8s (12 bars of 4/4)
  const buf = new Float32Array(Math.floor(totalBeats * beat * SAMPLE_RATE));

  const chords = [
    [50, 57, 62, 65], // Dm
    [50, 57, 62, 65], // Dm
    [48, 55, 60, 64], // C
    [46, 53, 58, 62], // Bb
    [50, 57, 62, 65], // Dm
    [53, 60, 65, 69], // F
    [55, 62, 67, 71], // G
    [45, 52, 57, 64], // Am
    [46, 53, 58, 65], // Bbmaj
    [48, 55, 60, 67], // C
    [50, 57, 62, 69], // Dm
    [45, 52, 57, 64], // A5
  ];

  for (let bar = 0; bar < 12; bar++) {
    const barStart = bar * 4 * beat;
    const ch = chords[bar];
    addWarmStringsChord(buf, barStart, 4 * beat, ch, 0.20);

    // Rhythmic Age-of-Empires style lute ostinato
    const arp = [0, 2, 1, 3, 2, 3, 1, 2];
    for (let s = 0; s < 8; s++) {
      addPluckNote(buf, barStart + s * 0.5 * beat, 0.9, ch[arp[s]] + 12, 0.15);
    }
    // Deep bass pulse
    addPluckNote(buf, barStart, 1.5, ch[0] - 12, 0.24);
    addPluckNote(buf, barStart + 2.5 * beat, 1.0, ch[0] - 12, 0.16);

    // Ancient frame drum groove (DUM - tak - tak - DUM - tak)
    addFrameDrum(buf, barStart + 0.0 * beat, true);
    addFrameDrum(buf, barStart + 1.0 * beat, false);
    addFrameDrum(buf, barStart + 1.5 * beat, false);
    addFrameDrum(buf, barStart + 2.5 * beat, true);
    addFrameDrum(buf, barStart + 3.0 * beat, false);
    if (bar % 2 === 1) {
      addFrameDrum(buf, barStart + 3.5 * beat, false);
    }
  }

  // Heroic Mediterranean/Mythic flute theme (two phrases with breathing space!)
  const battleMelody = [
    // Phrase A (bars 1-4)
    [0, 1.0, 74], [1, 0.5, 76], [1.5, 0.5, 77], [2, 1.5, 79], [3.5, 0.5, 77],
    [4, 1.0, 76], [5, 1.0, 74], [6, 1.5, 72], [7.5, 0.5, 74],
    [8, 1.5, 76], [9.5, 0.5, 77], [10, 1.0, 79], [11, 1.0, 76],
    [12, 2.0, 74], [14, 1.5, 70],
    // Phrase B (bars 5-8)
    [16, 1.0, 74], [17, 0.5, 77], [17.5, 0.5, 79], [18, 1.5, 81], [19.5, 0.5, 79],
    [20, 1.0, 81], [21, 1.0, 84], [22, 1.5, 81], [23.5, 0.5, 79],
    [24, 1.5, 79], [25.5, 0.5, 77], [26, 1.0, 76], [27, 1.0, 79],
    [28, 3.0, 76],
    // Phrase C triumphant finish (bars 9-12)
    [32, 1.0, 77], [33, 1.0, 79], [34, 1.5, 81], [35.5, 0.5, 79],
    [36, 1.5, 79], [37.5, 0.5, 76], [38, 2.0, 72],
    [40, 1.5, 74], [41.5, 0.5, 76], [42, 1.0, 77], [43, 1.0, 74],
    [44, 3.2, 76],
  ];
  for (const [bStart, bDur, midi] of battleMelody) {
    addFluteNote(buf, bStart * beat, bDur * beat, midi, 0.23);
  }

  normalizeTrack(buf, 0.80);
  writeWav('music_battle.wav', buf);
}

console.log('Generated 10 SFX + 2 looping music tracks in', OUT_DIR);
