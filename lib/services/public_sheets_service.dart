import 'dart:convert';
import 'package:csv/csv.dart';
import 'package:http/http.dart' as http;

class PublicSheetsService {
  static Uri csvUri(String input) {
    final uri = Uri.tryParse(input.trim());
    final match = RegExp(
      r'^/spreadsheets/d/(e/)?([a-zA-Z0-9_-]+)(?:/|$)',
    ).firstMatch(uri?.path ?? '');
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'docs.google.com' ||
        match == null) {
      throw const FormatException('Google Sheets 공유 링크 또는 웹 게시 링크를 입력하세요.');
    }
    final gid =
        uri.queryParameters['gid'] ?? Uri.splitQueryString(uri.fragment)['gid'];
    if (gid != null && !RegExp(r'^\d+$').hasMatch(gid)) {
      throw const FormatException('시트 탭 번호를 확인하세요.');
    }
    // 사용자가 입력한 임의 주소로 요청하지 않고 Google의 CSV 경로만 구성한다.
    final published = match[1] != null;
    return Uri.https(
      'docs.google.com',
      published
          ? '/spreadsheets/d/e/${match[2]}/pub'
          : '/spreadsheets/d/${match[2]}/export',
      {
        if (published) 'output': 'csv' else 'format': 'csv',
        if (gid != null) 'gid': gid,
        if (uri.queryParameters.containsKey('resourcekey'))
          'resourcekey': uri.queryParameters['resourcekey']!,
      },
    );
  }

  static Future<List<List<Object?>>> read(String input) async {
    final url = csvUri(input);
    try {
      final response = await http.get(url).timeout(const Duration(seconds: 30));
      final body = utf8.decode(response.bodyBytes);
      if (response.statusCode == 200 &&
          body.trim().isNotEmpty &&
          !body.trimLeft().startsWith('<') &&
          !(response.headers['content-type'] ?? '').contains('html')) {
        return const CsvToListConverter(
          eol: '\n',
          shouldParseNumbers: false,
        ).convert(body.replaceAll('\r\n', '\n'));
      }
    } catch (_) {
      // 링크와 리소스 키를 사용자 오류 로그에 노출하지 않는다.
    }
    throw const FormatException(
      '공개 권한 또는 네트워크를 확인하세요. 브라우저에서 차단되면 CSV로 내려받아 가져오세요.',
    );
  }
}
