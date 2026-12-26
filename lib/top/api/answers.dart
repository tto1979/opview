// what comes from the network, read with care: of any size and shape until it's looked at. The device's own answers are neither too long
// nor malformed, but anything on the network can be asked in its place

import 'dart:async';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

/// a number that can be counted with: 1e999 is JSON too, and is infinite
num? numberOf(Object? v) => v is num && v.isFinite ? v : null;

int? intOf(Object? v) => numberOf(v)?.toInt();

List<Object?> listOf(Object? v) => v is List ? v : const [];

/// [v]'s maps, anything else in it left out
Iterable<Map<String, dynamic>> mapsOf(Object? v) => listOf(v).whereType<Map>().map((m) => {for (final e in m.entries) '${e.key}': e.value});

/// something the device says about itself, to be shown: one line, and not longer than [longest]
String plainLine(String text, {int longest = 40}) {
  final line = text.replaceAll(RegExp(r'[\p{C}\p{Z}]+', unicode: true), ' ').trim();
  return line.length > longest ? '${line.substring(0, longest)}…' : line;
}

class TooLong implements Exception {
  final int limit;

  const TooLong(this.limit);

  @override
  String toString() => 'more than $limit bytes';
}

/// the whole answer, up to [limit] bytes: more isn't read
Future<http.Response> readAnswer(http.StreamedResponse r, int limit) async {
  final body = BytesBuilder(copy: false);
  // left halfway, the rest isn't received either: that ends the connection
  await for (final chunk in r.stream) {
    if (body.length + chunk.length > limit) throw TooLong(limit);
    body.add(chunk);
  }
  return http.Response.bytes(body.takeBytes(), r.statusCode, request: r.request, headers: r.headers, reasonPhrase: r.reasonPhrase);
}

/// followed nowhere else: the device never sends the app on, and the pairing code would go along
http.Request requestTo(String method, Uri url, [Map<String, String>? headers]) => http.Request(method, url)
  ..followRedirects = false
  ..headers.addAll(headers ?? const {});

extension Limited on http.Client {
  /// get(), of an answer of at most [limit] bytes
  Future<http.Response> getUpTo(int limit, Uri url, {Map<String, String>? headers}) async =>
      readAnswer(await send(requestTo('GET', url, headers)), limit);

  /// post(), of an answer of at most [limit] bytes
  Future<http.Response> postUpTo(int limit, Uri url, {Map<String, String>? headers, required String body}) async =>
      readAnswer(await send(requestTo('POST', url, headers)..body = body), limit);
}
