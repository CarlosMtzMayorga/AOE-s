/**
 * Generates synthesized WAV SFX AND EPIC CINEMATIC ORCHESTRAL looping soundtracks
 * (war taiko/timpani drums, French horns, brass swells, spiccato strings, mythic choir,
 * hero trumpet lead, and concert-hall reverb) for Age of Realms.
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
  buffer.writeUInt16LE(1, 20);
  buffer.writeUInt16LE(1, 22);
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

// ==================== EPIC ORCHESTRAL SYNTHESIS ENGINE ====================

// Rich orchestral French Horn / Hero Brass section (additive bright harmonic brass with swell)
function addEpicBrass(buf, startSec, durSec, midi, vol) {
  const freq = midiToFreq(midi);
  const start = Math.floor(startSec * SAMPLE_RATE);
  const len = Math.floor(durSec * SAMPLE_RATE);
  for (let i = 0; i < len; i++) {
    const idx = (start + i) % buf.length;
    const t = i / SAMPLE_RATE;
    const atk = Math.min(1, t / 0.14);
    const rel = t > durSec - 0.18 ? Math.max(0, (durSec - t) / 0.18) : 1;
    const swell = 0.78 + 0.22 * Math.sin(Math.min(1, t / durSec) * Math.PI);
    const vib = 1 + 0.004 * Math.sin(2 * Math.PI * 5.0 * t);
    const f = freq * vib;
    const bright = Math.min(1, t / 0.22); // brass brightness bloom
    const s =
      0.55 * Math.sin(2 * Math.PI * f * t) +
      0.42 * bright * Math.sin(2 * Math.PI * f * 2 * t) +
      0.30 * bright * Math.sin(2 * Math.PI * f * 3 * t) +
      0.18 * bright * Math.sin(2 * Math.PI * f * 4 * t) +
      0.10 * bright * Math.sin(2 * Math.PI * f * 5 * t) +
      0.18 * Math.sin(2 * Math.PI * f * 1.004 * t); // ensemble unison thickness
    buf[idx] += s * atk * rel * swell * vol;
  }
}

// Driving Spiccato / Ostinato Epic Strings (short punchy bowed attack!)
function addSpiccatoString(buf, startSec, durSec, midi, vol) {
  const freq = midiToFreq(midi);
  const start = Math.floor(startSec * SAMPLE_RATE);
  const len = Math.floor(durSec * SAMPLE_RATE);
  for (let i = 0; i < len; i++) {
    const idx = (start + i) % buf.length;
    const t = i / SAMPLE_RATE;
    const env = Math.min(1, t / 0.015) * Math.exp(-t * 9.5);
    const s =
      0.55 * Math.sin(2 * Math.PI * freq * t) +
      0.35 * Math.sin(2 * Math.PI * freq * 2 * t) +
      0.22 * Math.sin(2 * Math.PI * freq * 3 * t) +
      0.14 * Math.sin(2 * Math.PI * freq * 1.005 * t) +
      0.06 * noise(i) * Math.exp(-t * 40); // bow rosin bite
    buf[idx] += s * env * vol;
  }
}

// Ethereal Mythic Choir + Full Lush String Ensemble Pad
function addChoirStringsChord(buf, startSec, durSec, midis, vol) {
  const start = Math.floor(startSec * SAMPLE_RATE);
  const len = Math.floor(durSec * SAMPLE_RATE);
  for (let i = 0; i < len; i++) {
    const idx = (start + i) % buf.length;
    const t = i / SAMPLE_RATE;
    const atk = Math.min(1, t / 0.55);
    const rel = t > durSec - 0.65 ? Math.max(0, (durSec - t) / 0.65) : 1;
    let sum = 0;
    for (const m of midis) {
      const f = midiToFreq(m);
      const detune = 1.0038;
      // Rich detuned choir-string lushness
      sum +=
        0.50 * Math.sin(2 * Math.PI * f * t) +
        0.24 * Math.sin(2 * Math.PI * f * detune * t) +
        0.24 * Math.sin(2 * Math.PI * f * (2 - detune) * t) +
        0.20 * Math.sin(2 * Math.PI * f * 2 * t) +
        0.10 * Math.sin(2 * Math.PI * f * 3 * t);
    }
    buf[idx] += (sum / midis.length) * atk * rel * vol;
  }
}

// Massive Cinematic War Taiko / Timpani Boom + Metallic Rim / Anvil Hit
function addWarTaiko(buf, startSec, power, pitchMidi = 38) {
  const baseFreq = midiToFreq(pitchMidi);
  const start = Math.floor(startSec * SAMPLE_RATE);
  const len = Math.floor(0.55 * SAMPLE_RATE);
  for (let i = 0; i < len; i++) {
    const idx = (start + i) % buf.length;
    const t = i / SAMPLE_RATE;
    const drop = baseFreq * (1 + 0.9 * Math.exp(-t * 22));
    const sub = Math.sin(2 * Math.PI * drop * t) * Math.exp(-t * 5.2);
    const punch = Math.sin(2 * Math.PI * drop * 2.1 * t) * Math.exp(-t * 14);
    const impact = noise(i) * Math.exp(-t * 26) * 0.45;
    buf[idx] += (sub * 0.85 + punch * 0.35 + impact) * power;
  }
}

// Cymbal / Epic Swell Crash
function addCymbalCrash(buf, startSec, vol) {
  const start = Math.floor(startSec * SAMPLE_RATE);
  const len = Math.floor(1.4 * SAMPLE_RATE);
  for (let i = 0; i < len; i++) {
    const idx = (start + i) % buf.length;
    const t = i / SAMPLE_RATE;
    const env = Math.min(1, t / 0.025) * Math.exp(-t * 2.4);
    const shimmer = (noise(i) * 0.6 + 0.25 * Math.sin(2 * Math.PI * 5230 * t) + 0.2 * Math.sin(2 * Math.PI * 7120 * t));
    buf[idx] += shimmer * env * vol;
  }
}

// Concert Hall Reverb (circular loop-seamless multi-tap reverb so loop boundary has ZERO click!)
function applySeamlessHallReverb(buf, wet = 0.28) {
  const n = buf.length;
  const taps = [
    [Math.floor(0.037 * SAMPLE_RATE), 0.42],
    [Math.floor(0.071 * SAMPLE_RATE), 0.34],
    [Math.floor(0.119 * SAMPLE_RATE), 0.26],
    [Math.floor(0.183 * SAMPLE_RATE), 0.18],
    [Math.floor(0.261 * SAMPLE_RATE), 0.12],
  ];
  const wetBuf = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    let acc = 0;
    for (const [delay, gain] of taps) {
      acc += buf[(i - delay + n) % n] * gain;
    }
    wetBuf[i] = acc;
  }
  for (let i = 0; i < n; i++) {
    buf[i] = buf[i] * (1 - wet * 0.4) + wetBuf[i] * wet;
  }
}

function normalizeTrack(buf, peakTarget = 0.88) {
  let maxVal = 0.0001;
  for (let i = 0; i < buf.length; i++) {
    const a = Math.abs(buf[i]);
    if (a > maxVal) maxVal = a;
  }
  const scale = peakTarget / maxVal;
  for (let i = 0; i < buf.length; i++) {
    // Soft warm analog limiter saturation for extra cinematic punch
    buf[i] = Math.tanh(buf[i] * scale * 1.15) * 0.92;
  }
}

// ==================== 11. EPIC MENU THEME ("Dawn of the Titans", D Minor, 26.6s seamless loop) ====================
{
  const bpm = 90;
  const beat = 60 / bpm;
  const totalBeats = 40; // 10 epic bars
  const buf = new Float32Array(Math.floor(totalBeats * beat * SAMPLE_RATE));

  // Classic Heroic Progression: Dm - Bb - F - C | Dm - Bb - Gm - A | Bb - C
  const prog = [
    { bass: 38, chord: [50, 57, 62, 65, 69] }, // Dm
    { bass: 34, chord: [46, 53, 58, 62, 65] }, // Bb
    { bass: 41, chord: [53, 60, 65, 69, 72] }, // F
    { bass: 36, chord: [48, 55, 60, 64, 67] }, // C
    { bass: 38, chord: [50, 57, 62, 65, 69] }, // Dm
    { bass: 34, chord: [46, 53, 58, 62, 65] }, // Bb
    { bass: 43, chord: [55, 62, 67, 70, 74] }, // Gm
    { bass: 33, chord: [45, 52, 57, 61, 64] }, // A major dramatic lift!
    { bass: 34, chord: [46, 53, 58, 62, 65] }, // Bb
    { bass: 36, chord: [48, 55, 60, 64, 67] }, // C -> resolves back to Dm!
  ];

  for (let bar = 0; bar < prog.length; bar++) {
    const t0 = bar * 4 * beat;
    const p = prog[bar];
    // Lush Choir & Strings Foundation
    addChoirStringsChord(buf, t0, 4 * beat, p.chord, 0.30);
    // Deep Sub-Brass Horn Drone on root
    addEpicBrass(buf, t0, 3.8 * beat, p.bass + 12, 0.28);

    // Driving 8th-note Epic Spiccato Strings Ostinato
    for (let s = 0; s < 8; s++) {
      const accent = (s === 0 || s === 3 || s === 6) ? 0.22 : 0.13;
      const note = p.chord[s % 3];
      addSpiccatoString(buf, t0 + s * 0.5 * beat, 0.35 * beat, note, accent);
    }

    // Thundering Cinematic War Taiko Drums
    addWarTaiko(buf, t0, 0.50, p.bass);
    addWarTaiko(buf, t0 + 1.5 * beat, 0.32, p.bass + 7);
    addWarTaiko(buf, t0 + 2.5 * beat, 0.42, p.bass);
    addWarTaiko(buf, t0 + 3.5 * beat, 0.28, p.bass + 5);
    if (bar === 0 || bar === 4 || bar === 8) {
      addCymbalCrash(buf, t0, 0.18);
    }
  }

  // Soaring Mythic French Horn & Trumpet Hero Theme!
  const heroMelody = [
    // Bars 1-4: Majestic call of the Gods
    [0, 2.0, 62], [2, 1.0, 65], [3, 1.0, 69],
    [4, 2.5, 70], [6.5, 0.5, 69], [7, 1.0, 65],
    [8, 2.0, 69], [10, 1.0, 72], [11, 1.0, 74],
    [12, 3.0, 72], [15, 1.0, 67],
    // Bars 5-8: Rising heroic climax!
    [16, 1.5, 69], [17.5, 0.5, 72], [18, 1.5, 74], [19.5, 0.5, 76],
    [20, 2.5, 77], [22.5, 0.5, 76], [23, 1.0, 74],
    [24, 2.0, 74], [26, 1.0, 72], [27, 1.0, 70],
    [28, 3.5, 69],
    // Bars 9-10: Triumphant brass fanfare bridge
    [32, 1.5, 70], [33.5, 0.5, 72], [34, 2.0, 74],
    [36, 1.5, 76], [37.5, 0.5, 74], [38, 2.0, 72],
  ];
  for (const [bStart, bDur, midi] of heroMelody) {
    addEpicBrass(buf, bStart * beat, bDur * beat, midi, 0.34);
    // Double an octave higher softly for shimmering orchestral lead!
    addEpicBrass(buf, bStart * beat, bDur * beat, midi + 12, 0.10);
  }

  applySeamlessHallReverb(buf, 0.32);
  normalizeTrack(buf, 0.88);
  writeWav('music_menu.wav', buf);
}

// ==================== 12. EPIC BATTLE THEME ("Clash of Empires", D Minor, 118 BPM, 24.4s seamless loop) ====================
{
  const bpm = 118;
  const beat = 60 / bpm;
  const totalBeats = 48; // 12 high-energy war bars
  const buf = new Float32Array(Math.floor(totalBeats * beat * SAMPLE_RATE));

  const prog = [
    { bass: 38, chord: [50, 57, 62, 65] }, // Dm
    { bass: 38, chord: [50, 57, 62, 65] }, // Dm
    { bass: 34, chord: [46, 53, 58, 62] }, // Bb
    { bass: 36, chord: [48, 55, 60, 64] }, // C
    { bass: 38, chord: [50, 57, 62, 65] }, // Dm
    { bass: 41, chord: [53, 60, 65, 69] }, // F
    { bass: 43, chord: [55, 62, 67, 70] }, // Gm
    { bass: 33, chord: [45, 52, 57, 61] }, // A
    { bass: 34, chord: [46, 53, 58, 62] }, // Bb
    { bass: 36, chord: [48, 55, 60, 64] }, // C
    { bass: 38, chord: [50, 57, 62, 69] }, // Dm
    { bass: 33, chord: [45, 52, 57, 64] }, // A5
  ];

  for (let bar = 0; bar < prog.length; bar++) {
    const t0 = bar * 4 * beat;
    const p = prog[bar];
    addChoirStringsChord(buf, t0, 4 * beat, p.chord, 0.24);
    addEpicBrass(buf, t0, 2.0 * beat, p.bass + 12, 0.26);

    // Relentless Two-Steps-From-Hell style 16th/8th Spiccato String charge!
    const pat = [0, 1, 2, 1, 3, 2, 1, 2];
    for (let s = 0; s < 8; s++) {
      const vol = (s % 2 === 0) ? 0.22 : 0.14;
      addSpiccatoString(buf, t0 + s * 0.5 * beat, 0.3 * beat, p.chord[pat[s]], vol);
    }

    // Driving War Percussion Groove
    addWarTaiko(buf, t0, 0.52, p.bass);
    addWarTaiko(buf, t0 + 0.75 * beat, 0.25, p.bass + 12);
    addWarTaiko(buf, t0 + 1.5 * beat, 0.36, p.bass + 5);
    addWarTaiko(buf, t0 + 2.0 * beat, 0.44, p.bass);
    addWarTaiko(buf, t0 + 3.0 * beat, 0.38, p.bass + 7);
    addWarTaiko(buf, t0 + 3.5 * beat, 0.30, p.bass + 12);

    if (bar % 4 === 0) {
      addCymbalCrash(buf, t0, 0.16);
    }
  }

  // Heroic Battle Brass & Horn Lead
  const battleLead = [
    [0, 1.5, 62], [1.5, 0.5, 65], [2, 1.0, 69], [3, 1.0, 67],
    [4, 1.5, 65], [5.5, 0.5, 64], [6, 2.0, 62],
    [8, 1.5, 70], [9.5, 0.5, 69], [10, 1.0, 65], [11, 1.0, 67],
    [12, 2.5, 67], [14.5, 1.5, 72],
    [16, 1.5, 74], [17.5, 0.5, 72], [18, 1.0, 69], [19, 1.0, 72],
    [20, 2.0, 77], [22, 1.0, 76], [23, 1.0, 74],
    [24, 1.5, 74], [25.5, 0.5, 72], [26, 1.0, 70], [27, 1.0, 72],
    [28, 3.0, 69],
    [32, 1.5, 70], [33.5, 0.5, 74], [34, 2.0, 77],
    [36, 1.5, 76], [37.5, 0.5, 74], [38, 2.0, 72],
    [40, 2.0, 74], [42, 1.0, 72], [43, 1.0, 69],
    [44, 3.5, 69],
  ];
  for (const [bStart, bDur, midi] of battleLead) {
    addEpicBrass(buf, bStart * beat, bDur * beat, midi, 0.34);
    addEpicBrass(buf, bStart * beat, bDur * beat, midi + 12, 0.11);
  }

  applySeamlessHallReverb(buf, 0.28);
  normalizeTrack(buf, 0.88);
  writeWav('music_battle.wav', buf);
}

console.log('Generated 10 SFX + 2 EPIC ORCHESTRAL looping soundtracks in', OUT_DIR);
