import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../core/vault_blob_bridge.dart';
import '../../domain/vault_models.dart';

class VaultThumbnailImage extends StatefulWidget {
  const VaultThumbnailImage({super.key, required this.item, this.bridge});

  final VaultItemRecord item;
  final VaultBlobBridge? bridge;

  @override
  State<VaultThumbnailImage> createState() => _VaultThumbnailImageState();
}

class _VaultThumbnailImageState extends State<VaultThumbnailImage> {
  Future<Uint8List?>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant VaultThumbnailImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.item.thumbnailBlobId != widget.item.thumbnailBlobId ||
        oldWidget.item.keyEpoch != widget.item.keyEpoch) {
      _load();
    }
  }

  void _load() {
    final blobId = widget.item.thumbnailBlobId;
    _future = blobId == null
        ? null
        : (widget.bridge ?? VaultBlobBridge()).loadThumbnail(blobId, widget.item.keyEpoch);
  }

  Widget _fallback(BuildContext context) {
    final icon = switch (widget.item.category) {
      MediaCategory.photo => Icons.image_outlined,
      MediaCategory.video => Icons.videocam_outlined,
      MediaCategory.file => Icons.description_outlined,
    };
    return Center(
      child: Icon(icon, size: 32, color: Theme.of(context).colorScheme.onSurfaceVariant),
    );
  }

  @override
  Widget build(BuildContext context) {
    final future = _future;
    if (future == null) return _fallback(context);
    return FutureBuilder<Uint8List?>(
      future: future,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (snapshot.connectionState == ConnectionState.done && bytes != null && bytes.isNotEmpty) {
          return Image.memory(
            bytes,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (context, _, __) => _fallback(context),
          );
        }
        return _fallback(context);
      },
    );
  }
}
