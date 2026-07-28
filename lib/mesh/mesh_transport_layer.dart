import '../models/models.dart';
import 'mesh_protocol.dart';

/// A peer appearing on / disappearing from the mesh.
class PeerEvent {
  const PeerEvent({
    required this.kind,
    required this.peerId,
    this.name = '',
    this.role = DeviceRole.victim,
    this.transport = MeshTransport.bluetooth,
    this.signalStrength = 0.5,
    this.hops = 1,
  });

  final PeerEventKind kind;
  final String peerId;
  final String name;
  final DeviceRole role;
  final MeshTransport transport;
  final double signalStrength;
  final int hops;
}

enum PeerEventKind { connected, lost }

/// A file that finished streaming in from a peer.
/// [transferId] equals the id of the chat envelope announcing the file.
class FileArrival {
  const FileArrival(this.transferId, this.path);

  final String transferId;

  /// Local path the received file was saved to.
  final String path;
}

/// Radio-edge abstraction for the mesh.
///
/// Implementations:
///  - [SimulatedTransport]: demo peers + simulated acks (emulator / demo mode)
///  - [NearbyTransport]: real Bluetooth / Wi-Fi Direct links via the
///    Google Nearby Connections API (Android devices)
///
/// Everything above this interface — relaying, dedupe, TTL,
/// store-carry-forward — is identical in both modes ([RelayEngine]).
abstract class MeshTransportLayer {
  /// Peers connecting to / dropping off the local radio.
  Stream<PeerEvent> get peerEvents;

  /// Envelopes arriving from connected peers.
  Stream<MeshEnvelope> get inbound;

  bool get isRunning;

  /// Number of directly connected peers.
  int get connectedPeerCount;

  /// Begin advertising + discovering as [localName].
  /// [localId] is this node's stable mesh id, shared with peers so
  /// conversations survive radio reconnections.
  Future<void> start({
    required String localId,
    required String localName,
    required DeviceRole role,
  });

  Future<void> stop();

  /// Send an envelope to every directly connected peer.
  Future<void> sendToAll(MeshEnvelope envelope);

  /// Stream a file to every directly connected peer. Runs on a separate
  /// payload channel so chat messages stay responsive during transfer.
  /// Files transfer over direct links only (no multi-hop relay).
  Future<void> sendFileToAll(String transferId, String filePath);

  /// Files that finished arriving from peers.
  Stream<FileArrival> get fileArrivals;
}
