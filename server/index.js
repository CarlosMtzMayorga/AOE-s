/**
 * Age of Realms — Lightweight Online Room-Code Relay & Matchmaking Server.
 *
 * Compatible with mobile 4G/5G NAT and home WiFi (standard HTTP/WSS port 443 when deployed).
 * Handles:
 *  - Short shareable private room codes (e.g. AOE-742)
 *  - Unified Lobby synchronization (name, color, team, AI bots, map preset)
 *  - Host migration if host leaves lobby
 *  - Deterministic 100ms (2-tick) lockstep command turn broadcasting
 */
const http = require('http');
const { WebSocketServer } = require('ws');

const BOT_NAMES = ['Bot Esparta', 'Bot Atenas', 'Bot Troya', 'Bot Olimpo'];
const MAX_PLAYERS = 4;

function generateRoomCode(existing) {
  for (let attempt = 0; attempt < 50; attempt++) {
    const num = Math.floor(100 + Math.random() * 900);
    const code = `AOE-${num}`;
    if (!existing.has(code)) return code;
  }
  const suffix = Math.random().toString(36).slice(2, 6).toUpperCase();
  return `AOE-${suffix}`;
}

function createRelayServer({ port = process.env.PORT || 8080 } = {}) {
  const rooms = new Map();

  const httpServer = http.createServer((req, res) => {
    if (req.url === '/health' || req.url === '/') {
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(
        JSON.stringify({
          status: 'ok',
          game: 'Age of Realms',
          activeRooms: rooms.size,
        }),
      );
      return;
    }
    res.writeHead(404);
    res.end('Not Found');
  });

  const wss = new WebSocketServer({ server: httpServer });

  function pickFreeColor(players) {
    const used = new Set(players.map((p) => p.colorIndex));
    for (let i = 0; i < 6; i++) {
      if (!used.has(i)) return i;
    }
    return 0;
  }

  function sendJson(ws, data) {
    if (ws && ws.readyState === ws.OPEN) {
      ws.send(JSON.stringify(data));
    }
  }

  function serializeLobby(room) {
    return {
      roomCode: room.code,
      roomName: room.roomName,
      isLan: false,
      hostAddress: null,
      mapPreset: room.mapPreset,
      fastStart: room.fastStart,
      hostPlayerId: room.hostPlayerId,
      players: room.players,
    };
  }

  function broadcastRoom(room, data) {
    const encoded = JSON.stringify(data);
    for (const clientWs of room.sockets.values()) {
      if (clientWs.readyState === clientWs.OPEN) {
        clientWs.send(encoded);
      }
    }
  }

  function broadcastLobby(room) {
    broadcastRoom(room, { type: 'lobby', lobby: serializeLobby(room) });
  }

  function destroyRoom(code) {
    const room = rooms.get(code);
    if (!room) return;
    if (room.turnTimer) clearInterval(room.turnTimer);
    rooms.delete(code);
  }

  wss.on('connection', (ws) => {
    let joinedRoom = null;
    let myPlayerId = null;

    ws.on('message', (rawBuf) => {
      let msg;
      try {
        msg = JSON.parse(rawBuf.toString('utf8'));
      } catch {
        return;
      }

      const type = msg.type;

      // 1. Create Private Room
      if (type === 'create_room' && !joinedRoom) {
        const code = generateRoomCode(rooms);
        const hostName = String(msg.name || 'Anfitrión').slice(0, 20);
        const colorIndex = Number.isInteger(msg.colorIndex) ? msg.colorIndex % 6 : 0;

        const room = {
          code,
          roomName: `Sala de ${hostName}`,
          mapPreset: 0,
          fastStart: false,
          hostPlayerId: 1,
          nextPlayerId: 2,
          inMatch: false,
          currentTick: 0,
          pendingCmds: [],
          turnTimer: null,
          sockets: new Map([[1, ws]]),
          players: [
            {
              playerId: 1,
              name: hostName,
              colorIndex,
              team: 1,
              isAi: false,
              aiDifficulty: 1,
              isHost: true,
              isReady: true,
            },
          ],
        };

        rooms.set(code, room);
        joinedRoom = room;
        myPlayerId = 1;

        sendJson(ws, {
          type: 'welcome',
          playerId: 1,
          lobby: serializeLobby(room),
        });
        return;
      }

      // 2. Join Private Room by Code
      if (type === 'join_room' && !joinedRoom) {
        const code = String(msg.roomCode || '').trim().toUpperCase();
        const room = rooms.get(code);
        if (!room) {
          sendJson(ws, { type: 'error', message: `No existe la sala ${code}` });
          ws.close();
          return;
        }
        if (room.inMatch) {
          sendJson(ws, { type: 'error', message: 'La partida ya comenzó' });
          ws.close();
          return;
        }
        if (room.players.length >= MAX_PLAYERS) {
          sendJson(ws, { type: 'error', message: 'La sala está llena (máx 4)' });
          ws.close();
          return;
        }

        const assignedId = room.nextPlayerId++;
        const desiredColor = Number.isInteger(msg.colorIndex) ? msg.colorIndex % 6 : null;
        const usedColors = new Set(room.players.map((p) => p.colorIndex));
        const colorIndex =
          desiredColor !== null && !usedColors.has(desiredColor)
            ? desiredColor
            : pickFreeColor(room.players);

        const slot = {
          playerId: assignedId,
          name: String(msg.name || `Jugador ${assignedId}`).slice(0, 20),
          colorIndex,
          team: room.players.length + 1,
          isAi: false,
          aiDifficulty: 1,
          isHost: false,
          isReady: true,
        };

        room.players.push(slot);
        room.sockets.set(assignedId, ws);
        joinedRoom = room;
        myPlayerId = assignedId;

        sendJson(ws, {
          type: 'welcome',
          playerId: assignedId,
          lobby: serializeLobby(room),
        });
        broadcastLobby(room);
        return;
      }

      if (!joinedRoom || myPlayerId === null) return;
      const room = joinedRoom;

      // 3. Player updates own name/color/team/ready
      if (type === 'update_player' && !room.inMatch) {
        const slot = room.players.find((p) => p.playerId === myPlayerId);
        if (!slot) return;
        if (typeof msg.name === 'string' && msg.name.trim()) {
          slot.name = msg.name.trim().slice(0, 20);
        }
        if (Number.isInteger(msg.colorIndex)) slot.colorIndex = msg.colorIndex % 6;
        if (Number.isInteger(msg.team)) slot.team = Math.max(1, Math.min(4, msg.team));
        if (typeof msg.isReady === 'boolean') slot.isReady = msg.isReady;
        broadcastLobby(room);
        return;
      }

      // 4. Host-only lobby management
      if (myPlayerId === room.hostPlayerId && !room.inMatch) {
        if (type === 'update_slot') {
          const slot = room.players.find((p) => p.playerId === msg.playerId);
          if (slot) {
            if (Number.isInteger(msg.colorIndex)) slot.colorIndex = msg.colorIndex % 6;
            if (Number.isInteger(msg.team)) slot.team = Math.max(1, Math.min(4, msg.team));
            if (Number.isInteger(msg.aiDifficulty)) {
              slot.aiDifficulty = Math.max(0, Math.min(2, msg.aiDifficulty));
            }
            broadcastLobby(room);
          }
          return;
        }

        if (type === 'update_settings') {
          if (Number.isInteger(msg.mapPreset)) room.mapPreset = msg.mapPreset;
          if (typeof msg.fastStart === 'boolean') room.fastStart = msg.fastStart;
          broadcastLobby(room);
          return;
        }

        if (type === 'add_ai' && room.players.length < MAX_PLAYERS) {
          const id = room.nextPlayerId++;
          room.players.push({
            playerId: id,
            name: BOT_NAMES[(id - 2) % BOT_NAMES.length],
            colorIndex: pickFreeColor(room.players),
            team: room.players.length + 1,
            isAi: true,
            aiDifficulty: Number.isInteger(msg.difficulty) ? msg.difficulty : 1,
            isHost: false,
            isReady: true,
          });
          broadcastLobby(room);
          return;
        }

        if (type === 'remove_slot' && msg.playerId !== room.hostPlayerId) {
          const sock = room.sockets.get(msg.playerId);
          if (sock) {
            sock.close();
            room.sockets.delete(msg.playerId);
          }
          room.players = room.players.filter((p) => p.playerId !== msg.playerId);
          broadcastLobby(room);
          return;
        }

        if (type === 'start_match') {
          room.inMatch = true;
          const seed = Math.floor(Math.random() * 0x7fffffff);
          const config = {
            seed,
            mapPreset: room.mapPreset,
            fastStart: room.fastStart,
            players: room.players,
            isMultiplayer: true,
          };
          broadcastRoom(room, { type: 'match_start', config });

          room.currentTick = 0;
          room.turnTimer = setInterval(() => {
            room.currentTick += 2;
            const cmds = room.pendingCmds;
            room.pendingCmds = [];
            broadcastRoom(room, {
              type: 'turn',
              packet: { tick: room.currentTick, cmds },
            });
          }, 100);
          return;
        }
      }

      // 5. In-game deterministic lockstep command
      if (type === 'cmd' && room.inMatch && msg.cmd) {
        if (msg.cmd.p === myPlayerId) {
          room.pendingCmds.push(msg.cmd);
        }
        return;
      }

      // 6. Chat message (works in Lobby and In-Game, supports All or Team-only)
      if (type === 'chat') {
        const text = String(msg.text || '').trim().slice(0, 140);
        if (!text) return;
        const sender = room.players.find((p) => p.playerId === myPlayerId);
        if (!sender) return;
        const teamOnly = Boolean(msg.teamOnly);
        const chatMsg = {
          senderId: sender.playerId,
          senderName: sender.name,
          colorIndex: sender.colorIndex,
          text,
          teamOnly,
          timestampMs: Date.now(),
        };
        const encoded = JSON.stringify({ type: 'chat', msg: chatMsg });
        for (const [pid, clientWs] of room.sockets.entries()) {
          if (clientWs.readyState !== clientWs.OPEN) continue;
          if (teamOnly) {
            const target = room.players.find((p) => p.playerId === pid);
            if (!target || target.team !== sender.team) continue;
          }
          clientWs.send(encoded);
        }
      }
    });

    ws.on('close', () => {
      if (!joinedRoom || myPlayerId === null) return;
      const room = joinedRoom;
      room.sockets.delete(myPlayerId);

      if (room.sockets.size === 0) {
        destroyRoom(room.code);
        return;
      }

      if (!room.inMatch) {
        room.players = room.players.filter((p) => p.playerId !== myPlayerId);
        // Host handoff to next human player
        if (myPlayerId === room.hostPlayerId) {
          const nextHuman = room.players.find((p) => !p.isAi);
          if (nextHuman) {
            room.hostPlayerId = nextHuman.playerId;
            nextHuman.isHost = true;
          } else {
            destroyRoom(room.code);
            return;
          }
        }
        broadcastLobby(room);
      }
    });
  });

  function start() {
    return new Promise((resolve) => {
      httpServer.listen(port, () => {
        const addr = httpServer.address();
        resolve({ port: addr.port, httpServer, wss });
      });
    });
  }

  function close() {
    for (const code of [...rooms.keys()]) destroyRoom(code);
    return new Promise((resolve) => {
      wss.close(() => httpServer.close(() => resolve()));
    });
  }

  return { start, close, rooms };
}

if (require.main === module) {
  const srv = createRelayServer();
  srv.start().then(({ port }) => {
    console.log(`Age of Realms Relay Server listening on port ${port}`);
  });
}

module.exports = { createRelayServer };
