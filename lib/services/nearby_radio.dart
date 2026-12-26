import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:nearby_connections/nearby_connections.dart';

import '../core/engine.dart';
import 'far_radio.dart';

/// Google's Nearby Connections picks the best link both phones have:
/// Bluetooth Classic, Bluetooth Low Energy, and Wi-Fi for large files.
class NearbyRadio extends PeerRadio {
  static const _service = 'app.bluvia';
  static const _strategy = Strategy.P2P_CLUSTER;
  final _nearby = Nearby();
  String _name = '';
  final _files = <int>{};
  final _fromPeer = <int>{};
  final _backlog = <String, int>{};

  @override
  Future<void> start(String name) async {
    _name = name;
    await _nearby.stopAdvertising();
    await _nearby.startAdvertising(
      name,
      _strategy,
      serviceId: _service,
      onConnectionInitiated: _onInitiated,
      onConnectionResult: _onResult,
      onDisconnected: _onDown,
    );
  }

  @override
  Future<void> look(bool on) async {
    await _nearby.stopDiscovery();
    if (!on) return;
    await _nearby.startDiscovery(
      _name,
      _strategy,
      serviceId: _service,
      onEndpointFound: (ep, name, _) => events.found(ep, name),
      onEndpointLost: (ep) {
        if (ep != null) events.lost(ep);
      },
    );
  }

  @override
  Future<void> stop() async {
    await _nearby.stopAdvertising();
    await _nearby.stopDiscovery();
    await _nearby.stopAllEndpoints();
    _files.clear();
    _fromPeer.clear();
    _backlog.clear();
  }

  @override
  Future<void> connect(String ep) => _nearby.requestConnection(
    _name,
    ep,
    onConnectionInitiated: _onInitiated,
    onConnectionResult: _onResult,
    onDisconnected: _onDown,
  );

  @override
  Future<void> disconnect(String ep) => _nearby.disconnectFromEndpoint(ep);

  // Anyone may open a link; who they are is checked right after.
  void _onInitiated(String ep, ConnectionInfo info) {
    _nearby
        .acceptConnection(
          ep,
          onPayLoadRecieved: _onPayload,
          onPayloadTransferUpdate: _onTransfer,
        )
        .catchError((_) {
          events.connectFailed(ep);
          return false;
        });
  }

  void _onResult(String ep, Status status) {
    if (status == Status.CONNECTED) {
      _backlog[ep] = 0;
      events.linkUp(ep);
    } else {
      events.connectFailed(ep);
    }
  }

  void _onDown(String ep) {
    _backlog.remove(ep);
    events.linkDown(ep);
  }

  @override
  Future<void> send(String ep, Uint8List data, {bool droppable = false}) async {
    final waiting = _backlog[ep] ?? 0;
    if (droppable && waiting > 12) return;
    _backlog[ep] = waiting + 1;
    try {
      await _nearby.sendBytesPayload(ep, data);
    } catch (_) {
      // The link just went away; unconfirmed messages are sent again later.
    }
  }

  @override
  Future<int> sendFile(String ep, String path) async {
    final id = await _nearby.sendFilePayload(ep, path);
    _files.add(id);
    return id;
  }

  @override
  Future<void> cancel(int payload) => _nearby.cancelPayload(payload);

  void _onPayload(String ep, Payload p) {
    if (p.type == PayloadType.BYTES) {
      _fromPeer.add(p.id);
      events.received(ep, p.bytes!);
    } else if (p.type == PayloadType.FILE) {
      _files.add(p.id);
      // ignore: deprecated_member_use
      final uri = p.uri ?? Uri.file(p.filePath!).toString();
      events.incomingFile(ep, p.id, uri);
    }
  }

  void _onTransfer(String ep, PayloadTransferUpdate u) {
    final over = u.status != PayloadStatus.IN_PROGRESS;
    if (_files.contains(u.id)) {
      if (over) _files.remove(u.id);
      events.transfer(
        ep,
        u.id,
        switch (u.status) {
          PayloadStatus.IN_PROGRESS => Transfer.running,
          PayloadStatus.SUCCESS => Transfer.done,
          _ => Transfer.failed,
        },
        u.bytesTransferred,
        u.totalBytes,
      );
    } else if (over && !_fromPeer.remove(u.id)) {
      final waiting = _backlog[ep] ?? 0;
      if (waiting > 0) _backlog[ep] = waiting - 1;
    }
  }

  @override
  Future<bool> saveIncoming(String uri, String dest) =>
      _nearby.copyFileAndDeleteOriginal(uri, dest);
}

class PhoneFarLink extends FarLink {
  @override
  Future<bool> call(String what, [Map<String, dynamic>? args]) async {
    Nearby().onLong = onEvent;
    try {
      return await Nearby().long(what, args);
    } catch (e) {
      debugPrint('long range $what: $e');
      return false;
    }
  }
}
