import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'depth_source.dart';
import 'heuristic_depth_estimator.dart';

typedef _Request = ({
  int id,
  TransferableTypedData rgba,
  int width,
  int height,
  Duration elapsed,
});

typedef _Response = ({
  int id,
  TransferableTypedData? depth,
  bool sceneCut,
  String? error,
});

/// Runs [HeuristicDepthEstimator] in its own isolate so the interface doesn't
/// stutter.
class IsolateDepthSource implements DepthSource {
  IsolateDepthSource._(this._isolate, this._requests, this._responses) {
    _responses.listen(_onResponse);
  }

  static Future<IsolateDepthSource> spawn() async {
    final handshake = ReceivePort();
    final responses = ReceivePort();
    final isolate = await Isolate.spawn(_run, (
      handshake.sendPort,
      responses.sendPort,
    ), debugName: 'depth');
    final requests = await handshake.first as SendPort;
    return IsolateDepthSource._(isolate, requests, responses);
  }

  final Isolate _isolate;
  final SendPort _requests;
  final ReceivePort _responses;
  final _pending = <int, (Completer<DepthMap>, int, int)>{};
  int _nextId = 0;
  bool _disposed = false;

  @override
  Future<DepthMap> estimate(
    Uint8List rgba,
    int width,
    int height,
    Duration elapsed,
  ) {
    if (_disposed) throw StateError('Depth source is closed');
    final id = _nextId++;
    final completer = Completer<DepthMap>();
    _pending[id] = (completer, width, height);
    final _Request request = (
      id: id,
      rgba: TransferableTypedData.fromList([rgba]),
      width: width,
      height: height,
      elapsed: elapsed,
    );
    _requests.send(request);
    return completer.future;
  }

  void _onResponse(Object? message) {
    final response = message as _Response;
    final entry = _pending.remove(response.id);
    if (entry == null) return;
    final (completer, width, height) = entry;
    final depth = response.depth;
    if (depth == null) {
      completer.completeError(
        StateError(response.error ?? 'Depth estimation failed'),
      );
      return;
    }
    completer.complete(
      DepthMap(
        values: depth.materialize().asUint8List(),
        width: width,
        height: height,
        sceneCut: response.sceneCut,
      ),
    );
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _isolate.kill(priority: Isolate.immediate);
    _responses.close();
    for (final (completer, _, _) in _pending.values) {
      completer.completeError(StateError('Depth source is closed'));
    }
    _pending.clear();
  }

  static void _run((SendPort, SendPort) ports) {
    final (handshake, responses) = ports;
    final requests = ReceivePort();
    handshake.send(requests.sendPort);
    final estimator = HeuristicDepthEstimator();
    requests.listen((message) {
      final request = message as _Request;
      _Response response;
      try {
        final map = estimator.process(
          request.rgba.materialize().asUint8List(),
          request.width,
          request.height,
          request.elapsed,
        );
        response = (
          id: request.id,
          depth: TransferableTypedData.fromList([map.values]),
          sceneCut: map.sceneCut,
          error: null,
        );
      } on Object catch (error, stack) {
        response = (
          id: request.id,
          depth: null,
          sceneCut: false,
          error: '$error\n$stack',
        );
      }
      responses.send(response);
    });
  }
}
