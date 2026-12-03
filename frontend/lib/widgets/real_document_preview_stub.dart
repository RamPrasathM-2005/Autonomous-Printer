import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../config/theme.dart';
import '../models/document.dart';
import '../services/api_service.dart';
import '../services/document_bytes_cache.dart';
import 'preview_page_label.dart';

class RealDocumentPreviewWidget extends StatefulWidget {
  final UploadedDocument document;
  final List<int>? selectedPages;
  final bool isLandscape;
  final bool isThumbnail;
  final double? width;
  final double? height;

  const RealDocumentPreviewWidget({
    super.key,
    required this.document,
    this.selectedPages,
    this.isLandscape = false,
    this.isThumbnail = false,
    this.width,
    this.height,
  });

  @override
  State<RealDocumentPreviewWidget> createState() => _RealDocumentPreviewState();
}

class _RealDocumentPreviewState extends State<RealDocumentPreviewWidget> {
  int _index = 0;
  UploadedDocument get document => widget.document;
  bool get isThumbnail => widget.isThumbnail;
  double? get width => widget.width;
  double? get height => widget.height;
  List<int> get _pages =>
      widget.selectedPages ?? List.generate(document.pages, (i) => i + 1);

  @override
  Widget build(BuildContext context) {
    if (_pages.isEmpty) {
      return SizedBox(
        width: width,
        height: height,
        child: const Center(child: Text('No pages selected')),
      );
    }
    _index = _index.clamp(0, _pages.length - 1);
    return Stack(
      children: [
        _buildPreview(context),
        if (!isThumbnail && document.isPdf && _pages.length > 1)
          Positioned(
            bottom: 8,
            right: 8,
            child: Material(
              color: Colors.black87,
              borderRadius: BorderRadius.circular(18),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Previous page',
                    icon: const Icon(Icons.chevron_left, color: Colors.white),
                    onPressed: _index > 0
                        ? () => setState(() => _index--)
                        : null,
                  ),
                  Text(
                    previewPageLabel(_pages[_index], _index + 1, _pages.length),
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                  IconButton(
                    tooltip: 'Next page',
                    icon: const Icon(Icons.chevron_right, color: Colors.white),
                    onPressed: _index < _pages.length - 1
                        ? () => setState(() => _index++)
                        : null,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPreview(BuildContext context) {
    final bytes = DocumentBytesCache.get(document.id);

    if (!document.isPdf && bytes != null && bytes.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(isThumbnail ? 6 : 10),
        child: Image.memory(
          bytes,
          width: width,
          height: height,
          fit: isThumbnail ? BoxFit.cover : BoxFit.contain,
        ),
      );
    }

    final previewUrl =
        '${ApiConfig.backendUrl}/api/documents/${document.id}/preview?page=${_pages[_index]}';
    final headers = ApiService().cachedPreviewHeaders();

    return ClipRRect(
      borderRadius: BorderRadius.circular(isThumbnail ? 6 : 10),
      child: Image.network(
        previewUrl,
        headers: headers.isEmpty ? null : headers,
        width: width,
        height: height,
        fit: isThumbnail ? BoxFit.cover : BoxFit.contain,
        loadingBuilder: (context, child, loadingProgress) {
          if (loadingProgress == null) return child;
          return Container(
            width: width,
            height: height,
            color: const Color(0xFFF1F5F9),
            child: const Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        },
        errorBuilder: (context, error, stackTrace) => _buildFallback(),
      ),
    );
  }

  Widget _buildFallback() {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(isThumbnail ? 6 : 8),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            document.isPdf ? Icons.picture_as_pdf_rounded : Icons.image_rounded,
            size: isThumbnail ? 16 : 36,
            color: document.isPdf
                ? const Color(0xFFDC2626)
                : const Color(0xFF2563EB),
          ),
          if (!isThumbnail) ...[
            const SizedBox(height: 8),
            Text(
              document.filename,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              '${document.pages} ${document.pages == 1 ? 'page' : 'pages'} · ${document.formattedSize}',
              style: const TextStyle(
                fontSize: 10,
                color: AppTheme.textSecondary,
              ),
            ),
          ] else ...[
            const SizedBox(height: 2),
            Text(
              '${document.pages}p',
              style: const TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.bold,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
