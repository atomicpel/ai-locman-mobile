import 'dart:typed_data';

import 'package:flutter/material.dart';

class ImagePreview extends StatelessWidget {
  const ImagePreview(this.bytes, {super.key});

  final Uint8List bytes;

  void _open(BuildContext context) {
    if (ModalRoute.of(context)?.isCurrent == false) return;
    showDialog<void>(
      context: context,
      useRootNavigator: false,
      builder: (_) => _ImageViewer(bytes),
    );
  }

  @override
  Widget build(BuildContext context) {
    const broken = Icon(Icons.broken_image_outlined,
        semanticLabel: 'Не удалось загрузить изображение');
    return SizedBox.square(
      dimension: 64,
      child: Semantics(
        button: true,
        label: 'Открыть изображение',
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () => _open(context),
            child: bytes.isEmpty
                ? broken
                : Image.memory(bytes,
                    cacheWidth: 144,
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                    errorBuilder: (_, __, ___) => broken),
          ),
        ),
      ),
    );
  }
}

class _ImageViewer extends StatefulWidget {
  const _ImageViewer(this.bytes);

  final Uint8List bytes;

  @override
  State<_ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<_ImageViewer> {
  final _controller = TransformationController();
  static const _maxScale = 5.0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _zoom(Size size, double factor) {
    final scale = (_controller.value.getMaxScaleOnAxis() * factor)
        .clamp(1.0, _maxScale)
        .toDouble();
    final center = size.center(Offset.zero);
    final origin = center - _controller.toScene(center) * scale;
    _controller.value = Matrix4.diagonal3Values(scale, scale, 1)
      ..setTranslationRaw(
        origin.dx.clamp(size.width * (1 - scale), 0.0).toDouble(),
        origin.dy.clamp(size.height * (1 - scale), 0.0).toDouble(),
        0,
      );
  }

  @override
  Widget build(BuildContext context) {
    final error = Center(
      child: Semantics(
        liveRegion: true,
        child: const Text('Не удалось загрузить изображение',
            style: TextStyle(color: Colors.white)),
      ),
    );
    return Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: LayoutBuilder(builder: (context, constraints) {
        return Stack(fit: StackFit.expand, children: [
          InteractiveViewer(
            transformationController: _controller,
            maxScale: _maxScale,
            child: widget.bytes.isEmpty
                ? error
                : Image.memory(widget.bytes,
                    fit: BoxFit.contain,
                    semanticLabel: 'Прикреплённое изображение',
                    errorBuilder: (_, __, ___) => error),
          ),
          Align(
            alignment: Alignment.topRight,
            child: Material(
              color: Colors.black87,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: 'Уменьшить',
                  color: Colors.white,
                  icon: const Icon(Icons.remove),
                  onPressed: () => _zoom(constraints.biggest, 0.5),
                ),
                IconButton(
                  tooltip: 'Увеличить',
                  color: Colors.white,
                  icon: const Icon(Icons.add),
                  onPressed: () => _zoom(constraints.biggest, 2),
                ),
                IconButton(
                  autofocus: true,
                  tooltip: 'Закрыть',
                  color: Colors.white,
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ]),
            ),
          ),
        ]);
      }),
    );
  }
}
