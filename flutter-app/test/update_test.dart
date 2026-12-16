import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:fishing/model.dart';
import 'package:fishing/update.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final windows in [true, false]) {
    test(
      'save, pause, resume and validate ${windows ? "exe" : "apk"}',
      () async {
        final tmp = await Directory.systemTemp.createTemp('vmp221-');
        final blob = List<int>.generate(1024, (i) => i % 251);
        final hash = sha256.convert(blob).toString();
        final name = windows ? 'V1ewMaaPetit.exe' : 'V1ewMaaPetit.apk';
        final item = ClientRelease.read({
          windows ? 'windows' : 'android': {
            'version': '2.2.1',
            'build': 12,
            'bytes': blob.length,
            'filename': name,
            'sha256': hash,
            'url': '/fishing/downloads/$name',
          },
        }, windows: windows);
        final starts = <int>[];
        late UpdateTransfer transfer;
        transfer = UpdateTransfer(
          windows: windows,
          directory: () async => tmp.path,
          reader: (file, start, attempt) async* {
            starts.add(start);
            if (start == 0) {
              yield blob.sublist(0, 292);
              transfer.pause();
              return;
            }
            yield blob.sublist(start);
          },
        );
        try {
          await transfer.start(item);
          expect(transfer.stage, DownloadStage.paused);
          expect(transfer.received, 292);
          await transfer.start(item);
          expect(starts, [0, 292]);
          expect(transfer.ready, isTrue);
          expect(await File(transfer.location).readAsBytes(), blob);
          expect(
            await transfer.verifiedName(item),
            endsWith(windows ? '.exe' : '.apk'),
          );
          await File(
            transfer.location,
          ).writeAsBytes(List.filled(blob.length, 1));
          await expectLater(transfer.verifiedName(item), throwsException);
          expect(transfer.ready, isFalse);
        } finally {
          transfer.dispose();
          await tmp.delete(recursive: true);
        }
      },
    );
  }
}
