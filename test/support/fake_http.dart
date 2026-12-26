import 'dart:async';
import 'dart:io';

/// A minimal HttpClient serving canned responses for the download path.
///
/// Only the members actually used by ModelManager.downloadModel are
/// implemented; everything else throws through noSuchMethod.
class FakeHttpClient implements HttpClient {
  FakeHttpClient(this._respond);

  final FutureOr<FakeHttpResponse> Function(Uri uri, HttpHeaders headers)
      _respond;

  @override
  Duration? connectionTimeout;

  @override
  void close({bool force = false}) {}

  @override
  Future<HttpClientRequest> getUrl(Uri url) async =>
      FakeHttpClientRequest(_respond, url);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

class FakeHttpClientRequest implements HttpClientRequest {
  FakeHttpClientRequest(this._respond, this.uri);

  final FutureOr<FakeHttpResponse> Function(Uri uri, HttpHeaders headers)
      _respond;

  @override
  final Uri uri;

  @override
  final FakeHttpHeaders headers = FakeHttpHeaders();

  @override
  Future<HttpClientResponse> close() async => await _respond(uri, headers);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

class FakeHttpHeaders implements HttpHeaders {
  final Map<String, String> values = <String, String>{};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name.toLowerCase()] = value.toString();
  }

  @override
  String? value(String name) => values[name.toLowerCase()];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

class FakeHttpResponse extends Stream<List<int>>
    implements HttpClientResponse {
  FakeHttpResponse({
    required this.statusCode,
    required List<int> body,
    Map<String, String> headers = const <String, String>{},
    Stream<List<int>>? bodyStream,
  })  : _body = body,
        _bodyStream = bodyStream {
    headers.forEach(
      (String name, String value) => this.headers.set(name, value),
    );
  }

  @override
  final int statusCode;

  @override
  final FakeHttpHeaders headers = FakeHttpHeaders();

  final List<int> _body;

  /// When set, replaces the single-chunk [body] stream. Lets a test hold the
  /// response open to create real overlap between two callers.
  final Stream<List<int>>? _bodyStream;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final Stream<List<int>> source =
        _bodyStream ?? Stream<List<int>>.fromIterable(<List<int>>[_body]);
    return source.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}
