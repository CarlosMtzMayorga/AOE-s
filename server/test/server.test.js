const test = require('node:test');
const assert = require('node:assert/strict');
const { WebSocket } = require('ws');
const { createRelayServer } = require('../index');

function waitForMessage(ws, predicate) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('Timeout waiting for WS message')), 4000);
    const onMsg = (buf) => {
      const data = JSON.parse(buf.toString('utf8'));
      if (predicate(data)) {
        clearTimeout(timer);
        ws.off('message', onMsg);
        resolve(data);
      }
    };
    ws.on('message', onMsg);
  });
}

test('Online relay: create room, join with code, start match, and sync lockstep commands', async () => {
  const server = createRelayServer({ port: 0 });
  const { port } = await server.start();
  const url = `ws://127.0.0.1:${port}`;

  const host = new WebSocket(url);
  await new Promise((r) => host.once('open', r));

  const hostWelcomePromise = waitForMessage(host, (m) => m.type === 'welcome');
  host.send(JSON.stringify({ type: 'create_room', name: 'Carlos', colorIndex: 0 }));
  const hostWelcome = await hostWelcomePromise;

  assert.equal(hostWelcome.playerId, 1);
  assert.match(hostWelcome.lobby.roomCode, /^AOE-[A-Z0-9]+$/);
  const code = hostWelcome.lobby.roomCode;

  // Second player joins with the room code
  const guest = new WebSocket(url);
  await new Promise((r) => guest.once('open', r));

  const guestWelcomePromise = waitForMessage(guest, (m) => m.type === 'welcome');
  guest.send(JSON.stringify({ type: 'join_room', roomCode: code, name: 'Hermano', colorIndex: 1 }));
  const guestWelcome = await guestWelcomePromise;

  assert.equal(guestWelcome.playerId, 2);
  assert.equal(guestWelcome.lobby.players.length, 2);

  // Host adds an AI bot and starts match
  const lobbyWithAi = waitForMessage(guest, (m) => m.type === 'lobby' && m.lobby.players.length === 3);
  host.send(JSON.stringify({ type: 'add_ai', difficulty: 2 }));
  await lobbyWithAi;

  const hostStartP = waitForMessage(host, (m) => m.type === 'match_start');
  const guestStartP = waitForMessage(guest, (m) => m.type === 'match_start');
  host.send(JSON.stringify({ type: 'start_match' }));
  const [hostStart, guestStart] = await Promise.all([hostStartP, guestStartP]);

  assert.equal(hostStart.config.seed, guestStart.config.seed);
  assert.equal(hostStart.config.players.length, 3);

  // Guest sends a move command and both host and guest receive it in the same turn packet
  const cmd = { t: 0, p: 2, e: [5], x: 20.5, y: 18.25 };
  const hostTurnP = waitForMessage(host, (m) => m.type === 'turn' && m.packet.cmds.length > 0);
  const guestTurnP = waitForMessage(guest, (m) => m.type === 'turn' && m.packet.cmds.length > 0);
  guest.send(JSON.stringify({ type: 'cmd', cmd }));

  const [hostTurn, guestTurn] = await Promise.all([hostTurnP, guestTurnP]);
  assert.equal(hostTurn.packet.tick, guestTurn.packet.tick);
  assert.deepEqual(hostTurn.packet.cmds[0], cmd);
  assert.deepEqual(guestTurn.packet.cmds[0], cmd);

  // Chat message relayed to everyone in the room
  const hostChatP = waitForMessage(host, (m) => m.type === 'chat');
  const guestChatP = waitForMessage(guest, (m) => m.type === 'chat');
  guest.send(JSON.stringify({ type: 'chat', text: '¡11 jaja voy con Minotauros!', teamOnly: false }));
  const [hostChat, guestChat] = await Promise.all([hostChatP, guestChatP]);
  assert.equal(hostChat.msg.senderName, 'Hermano');
  assert.equal(guestChat.msg.text, '¡11 jaja voy con Minotauros!');

  host.close();
  guest.close();
  await server.close();
});
