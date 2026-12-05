import 'package:age_of_realms/engine/commands.dart';
import 'package:age_of_realms/engine/models.dart';
import 'package:age_of_realms/network/lan_transport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('LanHostTransport and LanClientTransport sync lobby, match start, and commands',
      () async {
    const testPort = 45691;
    final host = await LanHostTransport.start(
      hostName: 'Carlos',
      colorIndex: 0,
      port: testPort,
    );

    try {
      final client = await LanClientTransport.connect(
        hostIp: '127.0.0.1',
        port: testPort,
        playerName: 'Primo',
        colorIndex: 2,
      );

      try {
        expect(client.localPlayerId, equals(2));

        // Wait until host lobby reflects the joined client name
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(host.currentLobby!.players.length, equals(2));

        // Add AI bot and start match
        await host.addAiBot(difficulty: AiDifficulty.normal);
        expect(host.currentLobby!.players.length, equals(3));

        final hostStartF = host.matchStartStream.first;
        final clientStartF = client.matchStartStream.first;
        await host.startMatch();
        final configs = await Future.wait([hostStartF, clientStartF]);

        expect(configs[0].seed, equals(configs[1].seed));
        expect(configs[0].players.length, equals(3));

        // Client sends a move command and both receive it on the exact same tick
        const cmd = GameCommand(
          type: CommandType.move,
          playerId: 2,
          entityIds: [7, 8],
          targetX: 19.5,
          targetY: 21.0,
        );
        final hostTurnF = host.turnStream
            .firstWhere((pkt) => pkt.commands.isNotEmpty)
            .timeout(const Duration(seconds: 3));
        final clientTurnF = client.turnStream
            .firstWhere((pkt) => pkt.commands.isNotEmpty)
            .timeout(const Duration(seconds: 3));

        client.sendCommand(cmd);
        final turns = await Future.wait([hostTurnF, clientTurnF]);

        expect(turns[0].executeTick, equals(turns[1].executeTick));
        expect(turns[0].commands.first.targetX, closeTo(19.5, 0.05));
        expect(turns[1].commands.first.entityIds, equals([7, 8]));

        // Client sends chat and host receives it
        final hostChatF =
            host.chatStream.first.timeout(const Duration(seconds: 2));
        client.sendChat('¡Ataca por el norte!');
        final chatMsg = await hostChatF;
        expect(chatMsg.text, equals('¡Ataca por el norte!'));
      } finally {
        await client.dispose();
      }
    } finally {
      await host.dispose();
    }
  });
}
