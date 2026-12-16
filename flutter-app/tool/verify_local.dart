import 'dart:convert';
import 'dart:io';
import 'package:fishing/ledger.dart';
import 'package:fishing/model.dart';
import 'package:fishing/network.dart';

Future<void> main(List<String> args) async {
  final root = args.first;
  final all = books(root);
  final prices = priceMap(
    readLocal(join(root, 'resource/data/material_prices.json')),
  );
  Map<String, dynamic> sorted(Json v) => Map.fromEntries(
    v.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
  );
  dynamic clean(dynamic v) => v is Map
      ? sorted(obj(v)).map((k, v) => MapEntry(k, clean(v)))
      : v is List
      ? v.map(clean).toList()
      : v;
  final hashList = <String>[];
  for (final b in all) {
    final raw = readLocal(b.file);
    final report = summarize(raw, prices)..remove('version');
    hashList.add(jsonEncode(clean(report)));
  }
  final api = DashboardApi();
  int? matches;
  try {
    final s = await api.local(12701, 'fishing-stats');
    matches = rows(
      s['accounts'],
    ).where((a) => all.any((b) => b.key == a['key'])).length;
  } catch (_) {}
  api.close();
  stdout.writeln(
    jsonEncode({
      'files': all.length,
      'active': all.where((b) => b.active).length,
      'accountMatches': matches,
      'reports': hashList,
    }),
  );
}
