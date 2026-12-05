import 'dart:async';
import 'dart:convert';
import 'dart:io';

const renderServiceUrl = 'https://concreto-en-obra-api.onrender.com';
final renderEndpoint = Uri.parse(renderServiceUrl);

typedef ServiceRequest =
    Future<Map<String, dynamic>> Function(
      Uri base,
      String path, {
      Map<String, Object>? body,
    });

class ServiceException implements Exception {
  const ServiceException(this.message, {this.field});
  final String message;
  final String? field;

  static ServiceException fromResponse(int status, Object? details) {
    final message = details is Map ? details['error'] : null;
    final field = details is Map ? details['field'] : null;
    return ServiceException(
      message is String
          ? message
          : 'El servicio de estimación no está disponible ahora. Intenta de nuevo.',
      field: status == 422 && field is String ? field : null,
    );
  }
}

Future<Map<String, dynamic>> requestService(
  Uri base,
  String path, {
  Map<String, Object>? body,
}) async {
  const wait = Duration(seconds: 75);
  final client = HttpClient()..connectionTimeout = wait;
  try {
    final request = await client
        .openUrl(body == null ? 'GET' : 'POST', base.replace(path: path))
        .timeout(wait);
    request.followRedirects = false;
    if (body != null) {
      final bytes = utf8.encode(jsonEncode(body));
      request.headers.contentType = ContentType.json;
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    final response = await request.close().timeout(wait);
    final data = await response.transform(utf8.decoder).join().timeout(wait);
    if (response.statusCode != 200) {
      final details =
          response.headers.contentType?.mimeType == 'application/json'
          ? jsonDecode(data)
          : null;
      throw ServiceException.fromResponse(response.statusCode, details);
    }
    return jsonDecode(data) as Map<String, dynamic>;
  } finally {
    client.close(force: true);
  }
}
