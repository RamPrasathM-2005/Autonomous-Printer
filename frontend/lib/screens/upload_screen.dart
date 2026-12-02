import '../config/order_limits.dart';
import '../widgets/app_scaffold.dart';
import '../widgets/help_action.dart';
import '../widgets/user_action.dart';
import '../widgets/user_orders_dock.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/api_error.dart';

import 'package:file_picker/file_picker.dart';

import '../config/api_config.dart';
import '../config/theme.dart';
import '../models/document.dart';
import '../models/print_server.dart';
import '../services/api_service.dart';
import '../services/document_bytes_cache.dart';
import '../services/document_scan_stub.dart'
    if (dart.library.js_interop) '../services/document_scan_web.dart';
import 'print_options_screen.dart';
import '../widgets/ui_state.dart';
import '../services/web_drag_drop_service.dart';
import '../services/web_app_prompt_service.dart';

// ---------------------------------------------------------------------------
// Security: dangerous extensions that must never be uploaded
// ---------------------------------------------------------------------------
const _kDangerousExtensions = [
  'exe',
  'bat',
  'sh',
  'js',
  'vbs',
  'ps1',
  'psm1',
  'psd1',
  'jar',
  'html',
  'htm',
  'php',
  'py',
  'rb',
  'pl',
  'cmd',
  'com',
  'msi',
  'dll',
  'scr',
  'hta',
  'wsf',
  'wsh',
];

/// Returns a non-null error string if the file fails security checks.
String? _validateFileBytes(String filename, List<int> bytes) {
  final ext = filename.contains('.')
      ? filename.split('.').last.toLowerCase()
      : '';

  const allowed = ['pdf', 'jpg', 'jpeg', 'png'];
  if (!allowed.contains(ext)) {
    if (_kDangerousExtensions.contains(ext)) {
      return '"$filename" is not allowed: potentially dangerous file type.';
    }
    return '"$filename" must be a PDF, JPG, or PNG file.';
  }

  if (bytes.length < 4) {
    return '"$filename" appears to be empty or corrupted.';
  }

  if (ext == 'pdf') {
    if (bytes[0] != 0x25 ||
        bytes[1] != 0x50 ||
        bytes[2] != 0x44 ||
        bytes[3] != 0x46) {
      return '"$filename" does not appear to be a valid PDF : content mismatch.';
    }
  } else if (ext == 'jpg' || ext == 'jpeg') {
    if (bytes[0] != 0xFF || bytes[1] != 0xD8 || bytes[2] != 0xFF) {
      return '"$filename" does not appear to be a valid JPEG image.';
    }
  } else if (ext == 'png') {
    if (bytes[0] != 0x89 ||
        bytes[1] != 0x50 ||
        bytes[2] != 0x4E ||
        bytes[3] != 0x47) {
      return '"$filename" does not appear to be a valid PNG image.';
    }
  }

  return null;
}

enum _DocumentSource { scan, upload }

class SelectedDocItem {
  final String name;
  final int size;
  final List<int> bytes;
  final int? pageCount;
  final bool scanned;
  bool isCompleted;
  String? error;

  SelectedDocItem({
    required this.name,
    required this.size,
    required this.bytes,
    this.pageCount,
    this.scanned = false,
    this.isCompleted = false,
    this.error,
  });

  String get fileExtension {
    final parts = name.split('.');
    return parts.length > 1 ? parts.last.toUpperCase() : 'DOC';
  }

  bool get isPdf => fileExtension == 'PDF';
  bool get isImage => ['JPG', 'JPEG', 'PNG'].contains(fileExtension);
}

class UploadScreen extends StatefulWidget {
  const UploadScreen({
    super.key,
    this.loadStations,
    this.loadDepartments,
    this.pickFiles,
    this.uploadDocument,
  });

  final Future<List<PrintServer>> Function()? loadStations;
  final Future<List<Map<String, dynamic>>> Function()? loadDepartments;
  final Future<List<PlatformFile>> Function()? pickFiles;
  final Future<UploadedDocument> Function(Uint8List bytes, String filename)?
  uploadDocument;

  @override
  State<UploadScreen> createState() => _UploadScreenState();
}

class _UploadScreenState extends State<UploadScreen>
    with SingleTickerProviderStateMixin {
  final ApiService _apiService = ApiService();

  final List<SelectedDocItem> _selectedFiles = [];
  bool _isUploading = false;
  bool _isChoosingDocument = false;
  int _scanNumber = 0;
  bool _isDragging = false;
  String _uploadStatusText = '';
  String? _uploadError;
  double _uploadProgress = 0.0;

  PrintServer? _selectedStation;
  List<PrintServer> _stations = [];
  List<Map<String, dynamic>> _departments = [];
  Map<String, dynamic>? _selectedDepartment;
  bool _isLoadingStations = true;

  @override
  void initState() {
    super.initState();
    _loadDepartmentsAndStations();
    if (kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _checkAppPrompt();
      });
    }
    WebDragDropService.register(
      onDragStateChange: (dragging) {
        if (mounted && _isDragging != dragging) {
          setState(() => _isDragging = dragging);
        }
      },
      onFileDropped: (name, bytes) {
        if (mounted && !_isUploading && !_isChoosingDocument) {
          _processRawFile(name: name, rawBytes: bytes);
          setState(() {});
        }
      },
    );
  }

  @override
  void dispose() {
    WebDragDropService.unregister();
    super.dispose();
  }

  Future<void> _loadDepartmentsAndStations() async {
    setState(() => _isLoadingStations = true);
    try {
      final depts =
          await (widget.loadDepartments?.call() ??
              _apiService.fetchDepartments());
      final deptId = _selectedDepartment != null
          ? _selectedDepartment!['id'] as int?
          : null;
      final stations =
          await (widget.loadStations?.call() ??
              _apiService.fetchPrintServers(departmentId: deptId));
      if (!mounted) return;
      setState(() {
        _departments = depts;
        _stations = stations;
        _selectedStation = null;
        if (stations.isNotEmpty) {
          _selectedStation = stations.firstWhere(
            (s) => s.id == ApiConfig.selectedStationId && s.canAcceptJobs,
            orElse: () => stations.firstWhere(
              (s) => s.canAcceptJobs,
              orElse: () => stations.first,
            ),
          );
        }
        _isLoadingStations = false;
        _uploadError = null;
      });
    } catch (e) {
      final recovered = await _apiService.checkHealth();
      if (recovered) {
        try {
          final depts =
              await (widget.loadDepartments?.call() ??
                  _apiService.fetchDepartments());
          final stations =
              await (widget.loadStations?.call() ??
                  _apiService.fetchPrintServers());
          if (!mounted) return;
          setState(() {
            _departments = depts;
            _stations = stations;
            _selectedStation = null;
            if (stations.isNotEmpty) {
              _selectedStation = stations.firstWhere(
                (s) => s.id == ApiConfig.selectedStationId && s.canAcceptJobs,
                orElse: () => stations.firstWhere(
                  (s) => s.canAcceptJobs,
                  orElse: () => stations.first,
                ),
              );
            }
            _isLoadingStations = false;
            _uploadError = null;
          });
          return;
        } catch (_) {}
      }

      if (!mounted) return;
      setState(() {
        _isLoadingStations = false;
        _uploadError = userError(e, fallback: 'Unable to reach print server.');
      });
    }
  }

  Future<void> _onDepartmentSelected(Map<String, dynamic>? dept) async {
    setState(() {
      _selectedDepartment = dept;
      _isLoadingStations = true;
    });
    try {
      final deptId = dept != null ? dept['id'] as int? : null;
      final stations = await _apiService.fetchPrintServers(
        departmentId: deptId,
      );
      if (!mounted) return;
      setState(() {
        _stations = stations;
        _selectedStation = null;
        if (stations.isNotEmpty) {
          _selectedStation = stations.firstWhere(
            (s) => s.id == ApiConfig.selectedStationId && s.canAcceptJobs,
            orElse: () => stations.firstWhere(
              (s) => s.canAcceptJobs,
              orElse: () => stations.first,
            ),
          );
        }
        _isLoadingStations = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isLoadingStations = false);
    }
  }

  Future<void> _openMobileApp() async {
    if (WebAppPromptService.openAndroidApp()) return;
    final uri = Uri.parse('https://nec.edu.in/achuppori');
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalNonBrowserApplication,
      );
      if (!launched) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _checkAppPrompt() async {
    if (!mounted || !kIsWeb) return;
    if (WebAppPromptService.hasSeenPromptThisSession()) return;
    if (!await WebAppPromptService.hasInstalledApp() ||
        !mounted ||
        WebAppPromptService.hasSeenPromptThisSession()) {
      return;
    }

    WebAppPromptService.markPromptSeenThisSession();
    _showAppPromptDialog();
  }

  void _showAppPromptDialog() {
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Mobile App Available',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'The Achuppori mobile app is available on your device. Would you like to open the app or continue on the website?',
                style: TextStyle(
                  fontSize: 14,
                  color: Color(0xFF475569),
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: const Text('Continue on website'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _openMobileApp();
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: const Text('Open app'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _downloadApk() async {
    try {
      if (!await _apiService.isApkAvailable()) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Android download is currently unavailable.'),
            ),
          );
        }
        return;
      }
      final launched = await launchUrl(
        Uri.parse('${ApiConfig.baseUrl}/downloads/achuppori.apk'),
        mode: LaunchMode.externalApplication,
      );
      if (!launched && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to open the download.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to download the app. Please try again.'),
          ),
        );
      }
    }
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  int get _totalSizeBytes => _selectedFiles.fold(0, (sum, f) => sum + f.size);

  void _processRawFile({
    required String name,
    required Uint8List rawBytes,
    int? pageCount,
    bool scanned = false,
  }) {
    if (_selectedFiles.length >= maxOrderFiles) {
      setState(() => _uploadError = orderFileLimitMessage);
      return;
    }
    if (rawBytes.isEmpty) {
      setState(() => _uploadError = 'Cannot read "$name": please try again.');
      return;
    }

    final List<int> fileBytes = rawBytes;

    final secError = _validateFileBytes(name, fileBytes);
    if (secError != null) {
      setState(() => _uploadError = secError);
      return;
    }

    if (!_selectedFiles.any(
      (f) => f.name == name && f.size == fileBytes.length,
    )) {
      _uploadError = null;
      _selectedFiles.add(
        SelectedDocItem(
          name: name,
          scanned: scanned,
          size: fileBytes.length,
          bytes: fileBytes,
          pageCount: pageCount,
        ),
      );
    }
  }

  Future<void> _chooseDocument({bool scanOnAndroid = false}) async {
    if (_isChoosingDocument || _isUploading) return;
    if (_selectedFiles.length >= maxOrderFiles) {
      setState(() => _uploadError = orderFileLimitMessage);
      return;
    }
    if (!kIsWeb && !scanOnAndroid) {
      await _pickFiles();
      return;
    }

    _isChoosingDocument = true;
    try {
      final compact = MediaQuery.sizeOf(context).width < 600;
      final choice = scanOnAndroid
          ? _DocumentSource.scan
          : compact
          ? await showModalBottomSheet<_DocumentSource>(
              context: context,
              useSafeArea: true,
              builder: (context) =>
                  const SafeArea(child: _DocumentSourceOptions()),
            )
          : await showDialog<_DocumentSource>(
              context: context,
              builder: (context) => const Dialog(
                child: SizedBox(width: 360, child: _DocumentSourceOptions()),
              ),
            );
      if (!mounted || choice == null) return;
      if (choice == _DocumentSource.upload) {
        await _pickFiles();
        return;
      }
      final scan = await scanDocument();
      if (!mounted || scan == null) return;
      String name;
      do {
        name = 'Scan ${++_scanNumber}.pdf';
      } while (_selectedFiles.any((item) => item.name == name));
      setState(() {
        _processRawFile(
          name: name,
          rawBytes: scan.bytes,
          pageCount: scan.pages,
          scanned: true,
        );
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _uploadError = 'Unable to open or prepare the scan. Try again.',
        );
      }
    } finally {
      _isChoosingDocument = false;
    }
  }

  Future<void> _pickFiles() async {
    if (_isUploading) return;
    setState(() {
      _uploadError = null;
    });

    try {
      // file_picker v13: pickFiles() returns List<PlatformFile> directly.
      // An empty list means the user dismissed the picker without selecting.
      final List<PlatformFile> files =
          await (widget.pickFiles?.call() ??
              FilePicker.pickFiles(
                type: FileType.custom,
                allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
              ));

      // User cancelled the picker: nothing to do.
      if (!mounted || files.isEmpty) return;

      final additions = files;
      if (_selectedFiles.length + additions.length > maxOrderFiles) {
        final remaining = maxOrderFiles - _selectedFiles.length;
        setState(
          () => _uploadError =
              'Select up to $remaining more files. Each order is limited to $maxOrderFiles files.',
        );
        return;
      }
      for (final file in additions) {
        final Uint8List rawBytes = await file.readAsBytes();
        if (!mounted) return;
        _processRawFile(name: file.name, rawBytes: rawBytes);
      }
      setState(() {});
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _uploadError = 'Unable to open this file. Choose another.';
      });
    }
  }

  void _removeFile(int index) {
    setState(() {
      _selectedFiles.removeAt(index);
      _uploadError = null;
    });
  }

  void _clearAllFiles() {
    if (_isUploading) return;
    setState(() {
      _selectedFiles.clear();
      _uploadError = null;
    });
  }

  Future<void> _handleNext() async {
    if (_isUploading || _isChoosingDocument) return;
    if (_selectedFiles.length > maxOrderFiles) {
      setState(() => _uploadError = orderFileLimitMessage);
      return;
    }
    final station = _selectedStation;
    if (_isLoadingStations || station == null || !station.canAcceptJobs) {
      setState(
        () => _uploadError =
            'No printers available. Choose another department or refresh.',
      );
      return;
    }
    if (_selectedFiles.isEmpty) {
      setState(() {
        _uploadError = 'Select a document.';
      });
      return;
    }

    setState(() {
      _isUploading = true;
      _uploadError = null;
      _uploadProgress = 0.0;
      for (final item in _selectedFiles) {
        item.isCompleted = false;
      }
    });

    try {
      final List<UploadedDocument> uploadedDocs = [];
      final total = _selectedFiles.length;

      for (int i = 0; i < total; i++) {
        final item = _selectedFiles[i];
        setState(() {
          _uploadStatusText = 'Uploading ${i + 1} of $total: ${item.name}';
          _uploadProgress = i / total;
        });

        final doc =
            await (widget.uploadDocument?.call(
                  Uint8List.fromList(item.bytes),
                  item.name,
                ) ??
                _apiService.uploadDocumentBytes(
                  bytes: item.bytes,
                  filename: item.name,
                ));
        DocumentBytesCache.put(doc.id, Uint8List.fromList(item.bytes));
        if (!mounted) return;

        setState(() {
          item.isCompleted = true;
          _uploadProgress = (i + 1) / total;
        });

        doc.sourceCategory = item.scanned ? "scan" : "upload";
        uploadedDocs.add(doc);
      }

      setState(() {
        _isUploading = false;
        _uploadProgress = 1.0;
      });

      if (!mounted) return;

      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (ctx) => PrintOptionsScreen(
            documents: uploadedDocs,
            selectedStationId: station.id,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _uploadError = userError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      appBar: _buildAppBar(),
      body: UiProcessingOverlay(
        isProcessing: _isUploading,
        title: 'Uploading files',
        message: _uploadStatusText,
        progress: _uploadProgress,
        child: Column(
          children: [
            // Station status bar
            _buildStatusBar(),
            // Scrollable body
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 20,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Error banner
                        if (_uploadError != null) ...[
                          _buildErrorBanner(),
                          const SizedBox(height: 16),
                        ],

                        // Upload zone
                        _buildDropzone(),
                        const SizedBox(height: 20),

                        // File list
                        if (_selectedFiles.isNotEmpty) ...[_buildFileList()],

                        const SizedBox(height: 32),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Persistent user orders dock
            const UserOrdersDock(),

            // Bottom bar
            _buildBottomBar(),
          ],
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      elevation: 0,
      backgroundColor: AppTheme.surfaceWhite,
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(1),
        child: Divider(height: 1, color: AppTheme.border),
      ),
      titleSpacing: 16,
      title: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              'assets/images/achuppori-logo.png',
              width: 38,
              height: 38,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) => Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: AppTheme.primary,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.print_rounded,
                  color: Colors.white,
                  size: 22,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Image.asset(
              'assets/images/achuppori-wordmark.png',
              width: 136,
              height: 42,
              fit: BoxFit.contain,
              alignment: Alignment.centerLeft,
              semanticLabel: 'Achuppori',
              errorBuilder: (context, error, stackTrace) => const Text(
                'Achuppori',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (kIsWeb && WebAppPromptService.isAndroidBrowser)
          IconButton(
            tooltip: 'Open in app',
            onPressed: _openMobileApp,
            icon: const Icon(Icons.open_in_new_rounded),
          ),
        if (kIsWeb)
          IconButton(
            onPressed: _downloadApk,
            icon: const Icon(
              Icons.android_rounded,
              size: 20,
              color: Color(0xFF059669),
            ),
            tooltip: 'Download Android App',
          ),
        const HelpAction(),
        const UserAction(),
        const SizedBox(width: 4),
      ],
    );
  }

  int get _readyPrinterCount => _stations
      .where((s) => s.canAcceptJobs)
      .expand((s) => s.printers)
      .where((p) => p.isAvailable)
      .length;

  Widget _buildStatusBar() {
    final selectedDeptName = _selectedDepartment != null
        ? '${_selectedDepartment!['code']} - ${_selectedDepartment!['name']}'
        : 'All Departments';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: PopupMenuButton<Map<String, dynamic>?>(
              tooltip: 'Select Department',
              enabled: !_isLoadingStations,
              onSelected: (dept) => _onDepartmentSelected(dept),
              itemBuilder: (_) => [
                const PopupMenuItem<Map<String, dynamic>?>(
                  value: null,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.apartment_rounded,
                      color: AppTheme.primary,
                    ),
                    title: Text('All Departments (Campus Wide)'),
                    subtitle: Text('Show all stations across campus'),
                  ),
                ),
                ..._departments.map((d) {
                  final deptId = d['id'];
                  final readyCount = _stations
                      .where((s) => s.canAcceptJobs && s.departmentId == deptId)
                      .expand((s) => s.printers)
                      .where((p) => p.isAvailable)
                      .length;
                  return PopupMenuItem<Map<String, dynamic>?>(
                    value: d,
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.school_outlined,
                        color: AppTheme.primary,
                      ),
                      title: Text('${d['code']} - ${d['name']}'),
                      subtitle: Text(
                        d['description'] != null &&
                                d['description'].toString().isNotEmpty
                            ? d['description'].toString()
                            : 'Department of ${d['name']}',
                      ),
                      trailing: readyCount > 0
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.green.shade50,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: Colors.green.shade300,
                                ),
                              ),
                              child: Text(
                                '$readyCount ready',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.green.shade800,
                                ),
                              ),
                            )
                          : null,
                    ),
                  );
                }),
              ],
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.apartment_rounded,
                      size: 16,
                      color: AppTheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        _isLoadingStations
                            ? 'Loading departments...'
                            : (_stations.isEmpty
                                  ? selectedDeptName
                                  : '$selectedDeptName ($_readyPrinterCount ${_readyPrinterCount == 1 ? 'printer' : 'printers'} ready)'),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.primary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const Icon(
                      Icons.expand_more,
                      size: 16,
                      color: AppTheme.primary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppTheme.dangerSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.dangerBorder),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: AppTheme.danger,
            size: 16,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _uploadError!,
              style: const TextStyle(fontSize: 13, color: AppTheme.danger),
            ),
          ),
          const SizedBox(width: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                onTap: () async {
                  setState(() => _uploadError = null);
                  await _loadDepartmentsAndStations();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.danger.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppTheme.dangerBorder),
                  ),
                  child: const Text(
                    'Retry',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.danger,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              GestureDetector(
                onTap: () => setState(() => _uploadError = null),
                child: const Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: AppTheme.danger,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDropzone() {
    return Semantics(
      label: kIsWeb ? 'Add document' : 'Upload PDF, JPG, or PNG files',
      button: true,
      child: Material(
        color: _isDragging
            ? AppTheme.primarySurface
            : Colors.white.withValues(alpha: .92),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: _isUploading ? null : _chooseDocument,
          borderRadius: BorderRadius.circular(14),
          child: CustomPaint(
            foregroundPainter: _UploadDashedBorder(
              color: _isDragging ? AppTheme.primary : AppTheme.primaryBorder,
            ),
            child: SizedBox(
              width: double.infinity,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 30,
                ),
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.primarySurface,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        kIsWeb
                            ? Icons.note_add_outlined
                            : Icons.file_upload_outlined,
                        size: 24,
                        color: AppTheme.primary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _isDragging
                          ? 'Drop files here'
                          : kIsWeb
                          ? 'Add document'
                          : 'Upload File',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      kIsWeb
                          ? 'Drop PDF, JPG, or PNG files here'
                          : 'Tap to browse files',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Up to 10 files per order',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    if (!kIsWeb &&
                        defaultTargetPlatform == TargetPlatform.android)
                      TextButton.icon(
                        onPressed: _isUploading
                            ? null
                            : () => _chooseDocument(scanOnAndroid: true),
                        icon: const Icon(Icons.document_scanner_outlined),
                        label: const Text('Scan & print'),
                      ),
                    if (!kIsWeb) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'PDF, JPG, PNG',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFileList() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '${_selectedFiles.length} file${_selectedFiles.length == 1 ? '' : 's'} selected',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _formatFileSize(_totalSizeBytes),
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textMuted,
                  ),
                ),
                if (!_isUploading) ...[
                  const SizedBox(width: 12),
                  TextButton(
                    onPressed: _clearAllFiles,
                    child: const Text(
                      'Clear all',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.danger,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _selectedFiles.length,
          separatorBuilder: (ctx, i) => const SizedBox(height: 8),
          itemBuilder: (ctx, index) {
            return _buildFileRow(_selectedFiles[index], index);
          },
        ),
      ],
    );
  }

  Widget _buildFileRow(SelectedDocItem file, int index) {
    final status = file.error != null
        ? 'Upload failed'
        : file.isCompleted
        ? 'Uploaded'
        : _isUploading
        ? 'Uploading'
        : 'Ready';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: file.error != null ? AppTheme.dangerBorder : AppTheme.border,
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppTheme.surfaceSubtle,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.border),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(7),
                  child: file.isImage
                      ? Image.memory(
                          Uint8List.fromList(file.bytes),
                          fit: BoxFit.cover,
                          cacheWidth: 96,
                          errorBuilder: (_, error, stack) => const Icon(
                            Icons.image_outlined,
                            size: 22,
                            color: AppTheme.primary,
                          ),
                        )
                      : const Icon(
                          Icons.description_outlined,
                          size: 22,
                          color: AppTheme.primary,
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${file.pageCount == null ? _formatFileSize(file.size) : '${file.pageCount} ${file.pageCount == 1 ? 'page' : 'pages'} / ${_formatFileSize(file.size)}'} / $status',
                      style: TextStyle(
                        fontSize: 12,
                        color: file.error != null
                            ? AppTheme.danger
                            : AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (file.isCompleted)
                const Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: Icon(
                    Icons.check_circle_outline,
                    size: 16,
                    color: AppTheme.primary,
                  ),
                ),
              IconButton(
                tooltip: 'Remove ${file.name}',
                onPressed: _isUploading ? null : () => _removeFile(index),
                icon: const Icon(Icons.close, size: 17),
                color: AppTheme.textSecondary,
              ),
            ],
          ),
          if (_isUploading && !file.isCompleted) ...[
            const SizedBox(height: 10),
            const LinearProgressIndicator(
              minHeight: 3,
              color: AppTheme.primary,
              backgroundColor: AppTheme.primarySurface,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBottomBar() {
    final hasFiles = _selectedFiles.isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        border: const Border(top: BorderSide(color: AppTheme.border)),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Row(
                children: [
                  // Status label : always shrinks, never wraps
                  Expanded(
                    child: Text(
                      hasFiles
                          ? '${_selectedFiles.length} ${_selectedFiles.length == 1 ? 'file' : 'files'} ready'
                          : 'No files selected',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: hasFiles
                            ? AppTheme.textPrimary
                            : AppTheme.textMuted,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  // Cancel button : only when there are files
                  if (hasFiles && !_isUploading) ...[
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _clearAllFiles,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      child: const Text('Clear'),
                    ),
                  ],
                  const SizedBox(width: 8),
                  // Continue / Upload button
                  FilledButton(
                    onPressed:
                        !hasFiles ||
                            _isUploading ||
                            _isLoadingStations ||
                            _selectedStation?.canAcceptJobs != true
                        ? null
                        : _handleNext,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_isUploading ? 'Uploading' : 'Continue'),
                        if (!_isUploading) ...[
                          const SizedBox(width: 8),
                          const Icon(Icons.arrow_forward_rounded, size: 16),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UploadDashedBorder extends CustomPainter {
  final Color color;
  const _UploadDashedBorder({required this.color});
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(.75),
          const Radius.circular(14),
        ),
      );
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    for (final metric in path.computeMetrics()) {
      for (double offset = 0; offset < metric.length; offset += 9) {
        canvas.drawPath(metric.extractPath(offset, offset + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_UploadDashedBorder oldDelegate) =>
      oldDelegate.color != color;
}

class _DocumentSourceOptions extends StatelessWidget {
  const _DocumentSourceOptions();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              'Add document',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          ListTile(
            leading: const Icon(Icons.document_scanner_outlined),
            title: const Text('Scan & print'),
            onTap: () => Navigator.pop(context, _DocumentSource.scan),
          ),
          ListTile(
            leading: const Icon(Icons.file_upload_outlined),
            title: const Text('Upload & print'),
            onTap: () => Navigator.pop(context, _DocumentSource.upload),
          ),
        ],
      ),
    );
  }
}
