import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:universal_html/html.dart' as html;

import '../../../Services/file_picker_service.dart';
import '../../../Services/free_trial_service.dart';
import '../../../Services/photo_resize_service.dart';
import '../../../Services/remote_photo_render_service.dart';
import '../../../Services/seo_helper.dart';
import '../../../Services/upload_context_service.dart';
import '../../../Services/wasm_document_service.dart';
import '../../../Utils/tool_navigation.dart';
import '../../../Widgets/quota_gate.dart';

/// Which experience the shared photo studio opens in.
enum PhotoWorkspaceMode { hdPhoto, poster }

class PhotoHdWorkspacePage extends StatefulWidget {
  final PhotoWorkspaceMode initialMode;

  const PhotoHdWorkspacePage({super.key, this.initialMode = PhotoWorkspaceMode.hdPhoto});

  @override
  State<PhotoHdWorkspacePage> createState() => _PhotoHdWorkspacePageState();
}

class _PhotoHdWorkspacePageState extends State<PhotoHdWorkspacePage> {
  static const _TargetKbRange _passportTargetRange = _TargetKbRange(
    min: 50,
    max: 100,
    defaultValue: 100,
  );
  static const _TargetKbRange _posterTargetRange = _TargetKbRange(
    min: 500,
    max: 2000,
    defaultValue: 1000,
  );

  final PhotoResizeService _photoResizeService = const PhotoResizeService();
  final GlobalKey _dropZoneKey = GlobalKey();
  bool _isDragOver = false;
  bool _hasShownPlanDialog = false;
  String _selectedPlanId = 'pro';
  String _selectedWorkspacePresetId = 'passport_photo';
  String? _activeSocialPresetId;

  PickedFileData? _selectedImage;
  PhotoSizePreset _selectedPreset = PhotoResizeService.presetById('passport');
  String _selectedDpi = '300';
  String _selectedAspectPreset = 'passport';
  String _selectedBackgroundColor = '#FFFFFF';
  bool _isPrintMode = true;
  String _webModeDpi = '150';
  PhotoOutputFormat _outputFormat = PhotoOutputFormat.jpg;
  int _maxTargetKb = 100;
  bool _enforceFileSizeLimit = true;
  bool _hdMode = true;
  bool _isProcessing = false;
  double _processingProgress = 0.0;
  Timer? _processingPulseTimer;
  bool _isRemovingBackground = false;
  bool _hasTransparentCutout = false;
  double _comparisonPosition = 0.5;
  Uint8List? _comparisonPreviewBytes;
  int _customWidth = 1080;
  int _customHeight = 1080;
  _StatusType _statusType = _StatusType.idle;
  String _statusMessage = 'Upload a passport photo or other image to start.';

  @override
  void initState() {
    super.initState();
    if (widget.initialMode == PhotoWorkspaceMode.poster) {
      _selectedWorkspacePresetId = 'poster_a4';
      _selectedPreset = PhotoResizeService.presetById('poster_a4');
      _selectedAspectPreset = 'poster';
      _maxTargetKb = _posterTargetRange.defaultValue;
      _statusMessage = 'Upload an image to start your poster or banner layout.';
      SeoHelper.apply(
        title: 'Poster Studio — Print-Ready A2/A3 Posters from Your Photos | GetReadyJob',
        description: 'Turn any photo into a print-ready A2/A3/A4 poster with HD upscaling and Hindi/Devanagari font support. Large poster sizes are rendered on our server. Free to start.',
        path: '/poster-workspace',
        keywords: 'photo to poster online, A2 A3 poster maker, print ready poster from photo, HD poster upscaler free, Hindi poster from photo',
      );
    } else {
      SeoHelper.apply(
        title: 'HD Photo Converter, Social Media Resizer & Poster Studio | GetReadyJob',
        description: 'Upscale photos to 4K HD, resize for Instagram/YouTube/LinkedIn, generate A2/A3 poster sizes, with Hindi/Devanagari fonts. Background removal and large poster sizes are processed on our server.',
        path: '/photo-hd',
        keywords: 'HD photo converter, Instagram photo resize, YouTube thumbnail size, LinkedIn banner resize, passport photo resize, poster generator A2 A3, Devanagari poster maker',
      );
    }
    _hydrateFromUploadContext();
    if (kIsWeb) {
      html.document.body?.addEventListener('dragover', _handleBodyDragOver);
      html.document.body?.addEventListener('dragleave', _handleBodyDragLeave);
      html.document.body?.addEventListener('drop', _handleBodyDrop);
    }
  }

  @override
  void dispose() {
    _processingPulseTimer?.cancel();
    if (kIsWeb) {
      html.document.body?.removeEventListener('dragover', _handleBodyDragOver);
      html.document.body?.removeEventListener('dragleave', _handleBodyDragLeave);
      html.document.body?.removeEventListener('drop', _handleBodyDrop);
    }
    super.dispose();
  }

  void _handleBodyDragOver(html.Event event) {
    event.preventDefault();
    if (!mounted) {
      return;
    }
    setState(() {
      _isDragOver = true;
    });
  }

  void _handleBodyDragLeave(html.Event event) {
    event.preventDefault();
    if (!mounted) {
      return;
    }
    setState(() {
      _isDragOver = false;
    });
  }

  void _handleBodyDrop(html.Event event) {
    event.preventDefault();
    if (!mounted) {
      return;
    }
    setState(() {
      _isDragOver = false;
    });

    final dataTransfer = (event as dynamic).dataTransfer;
    final files = dataTransfer?.files;
    if (files == null || files.isEmpty) {
      return;
    }

    final file = files.item(0);
    if (file == null) {
      return;
    }

    final reader = html.FileReader();
    reader.onLoad.listen((loadEvent) {
      final result = reader.result;
      if (result is String) {
        final dataUri = Uri.parse(result);
        final bytes = dataUri.data?.contentAsBytes();
        if (bytes != null) {
          _consumeDroppedFile(file.name, file.type, bytes);
        }
      }
    });
    reader.readAsDataUrl(file);
  }

  Future<void> _consumeDroppedFile(String name, String type, Uint8List bytes) async {
    final normalizedName = name.isEmpty ? 'dropped-image' : name;
    final allowed = ['jpg', 'jpeg', 'png', 'webp', 'bmp'];
    final extension = normalizedName.split('.').last.toLowerCase();
    if (!allowed.contains(extension)) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please drop a JPG, PNG, WEBP, or BMP image.')),
      );
      return;
    }

    if (!mounted) {
      return;
    }
    setState(() {
      _selectedImage = PickedFileData(name: normalizedName, size: bytes.length, bytes: bytes);
      _hasTransparentCutout = false;
      _statusType = _StatusType.idle;
      _statusMessage = 'Image dropped: $normalizedName';
    });

    Future<void>.microtask(_refreshComparisonPreview);
  }

  void _hydrateFromUploadContext() {
    final image = UploadContextService.getFirstCompatibleFile(
      ['jpg', 'jpeg', 'png', 'webp', 'bmp'],
    );
    if (image == null) {
      return;
    }

    setState(() {
      _selectedImage = image;
      _hasTransparentCutout = false;
      _statusType = _StatusType.idle;
      _statusMessage = 'Loaded image from workspace upload: ${image.name}';
    });
  }

  Future<void> _pickImage() async {
    final picked = await FilePickerService.pickFileData(
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'bmp'],
    );

    if (picked == null) {
      return;
    }

    UploadContextService.setLastPickedFile(picked);

    if (!mounted) {
      return;
    }

    setState(() {
      _selectedImage = picked;
      _hasTransparentCutout = false;
      _statusType = _StatusType.idle;
      _statusMessage = 'Image selected: ${picked.name}';
    });

    Future<void>.microtask(_refreshComparisonPreview);
  }

  bool get _isCustomWorkspacePreset => _selectedWorkspacePresetId == 'custom';

  String get _effectiveDpi => _isPrintMode ? '300' : _webModeDpi;

  PhotoRenderMode get _effectiveRenderMode {
    if (_isPrintMode) {
      return PhotoRenderMode.print300;
    }
    return _webModeDpi == '72' ? PhotoRenderMode.web72 : PhotoRenderMode.web150;
  }

  _WorkspacePresetOption get _selectedWorkspacePreset => _workspacePresetOptions.firstWhere(
        (option) => option.id == _selectedWorkspacePresetId,
        orElse: () => _workspacePresetOptions.first,
      );

  bool get _isPosterModeActive {
    if (_isCustomWorkspacePreset) {
      return _selectedAspectPreset == 'poster';
    }
    return _selectedWorkspacePreset.aspectPresetId == 'poster';
  }

  _TargetKbRange get _activeTargetRange =>
      _isPosterModeActive ? _posterTargetRange : _passportTargetRange;

  String get _targetSizeLabel {
    if (_maxTargetKb >= 1024) {
      final mb = _maxTargetKb / 1024;
      final precision = _maxTargetKb % 1024 == 0 ? 0 : 1;
      return '${mb.toStringAsFixed(precision)}MB';
    }
    return '${_maxTargetKb}KB';
  }

  void _syncTargetSizeRange({required bool resetToDefault}) {
    final range = _activeTargetRange;
    final nextValue = resetToDefault
        ? range.defaultValue
        : _maxTargetKb.clamp(range.min, range.max).toInt();
    _maxTargetKb = nextValue;
  }

  PhotoSizePreset get _effectivePreset {
    if (_isCustomWorkspacePreset) {
      return PhotoSizePreset(
        id: 'custom_${_customWidth}x$_customHeight',
        label: 'Custom $_customWidth x $_customHeight',
        width: _customWidth,
        height: _customHeight,
      );
    }
    return _selectedPreset;
  }

  void _startProcessingPulse() {
    _processingPulseTimer?.cancel();
    _processingPulseTimer = Timer.periodic(const Duration(milliseconds: 180), (timer) {
      if (!mounted || !_isProcessing) {
        timer.cancel();
        return;
      }
      setState(() {
        _processingProgress = (_processingProgress + 0.06).clamp(0.12, 0.92);
      });
    });
  }

  void _stopProcessingPulse() {
    _processingPulseTimer?.cancel();
    _processingPulseTimer = null;
  }

  void _applyCustomDimensionSeed(PhotoSizePreset preset) {
    setState(() {
      _customWidth = preset.width;
      _customHeight = preset.height;
      _selectedPreset = preset;
    });
  }

  void _updateCustomDimension({int? width, int? height}) {
    final nextWidth = width ?? _customWidth;
    final nextHeight = height ?? _customHeight;
    if (nextWidth < 100 || nextHeight < 100) {
      return;
    }
    setState(() {
      _customWidth = nextWidth;
      _customHeight = nextHeight;
    });
    Future<void>.microtask(_refreshComparisonPreview);
  }

  void _applyWorkspacePreset(String presetId, {bool refreshPreview = true}) {
    final allPresets = [..._workspacePresetOptions, ..._socialWorkspacePresets];
    final option = allPresets.firstWhere(
      (value) => value.id == presetId,
      orElse: () => _workspacePresetOptions.first,
    );

    setState(() {
      _selectedWorkspacePresetId = option.id;
      if (!option.isCustom) {
        _selectedPreset = PhotoResizeService.presetById(option.presetId);
        _customWidth = _selectedPreset.width;
        _customHeight = _selectedPreset.height;
        _selectedAspectPreset = option.aspectPresetId;
        _selectedDpi = option.dpi;
      }
      _syncTargetSizeRange(resetToDefault: true);
    });

    if (refreshPreview) {
      Future<void>.microtask(_refreshComparisonPreview);
    }
  }

  void _applySocialPreset(String presetId) {
    _applyWorkspacePreset(presetId, refreshPreview: true);
    setState(() {
      _activeSocialPresetId = presetId;
      // Social output is screen-based — use web DPI and PNG for best quality.
      _isPrintMode = false;
      _webModeDpi = '150';
      _outputFormat = PhotoOutputFormat.png;
    });
    if (_selectedImage != null) {
      Future<void>.microtask(_generatePhoto);
    } else {
      setState(() {
        _statusType = _StatusType.idle;
        _statusMessage = 'Preset applied. Upload an image to generate.';
      });
    }
  }

  Widget _lockedSpecChip(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFD8E5F5)),
      ),
      child: Text(
        '$label: $value',
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: Color(0xFF0F172A),
        ),
      ),
    );
  }

  Future<void> _refreshComparisonPreview() async {
    final selectedImage = _selectedImage;
    if (selectedImage == null) {
      if (!mounted) {
        return;
      }
      setState(() {
        _comparisonPreviewBytes = null;
      });
      return;
    }

    try {
      final preview = await _photoResizeService.upscalePhoto(
        bytes: selectedImage.bytes,
        fileName: selectedImage.name,
        preset: _effectivePreset,
        enableHdMode: _hdMode,
        dpi: _effectiveDpi,
        backgroundColor: _selectedBackgroundColor,
        maxTargetKb: _maxTargetKb,
        aspectPresetId: _selectedAspectPreset,
        renderMode: _effectiveRenderMode,
        outputFormat: _outputFormat,
        enforceFileSizeLimit: _enforceFileSizeLimit,
        previewOnly: true,
      );

      if (!mounted) {
        return;
      }
      setState(() {
        _comparisonPreviewBytes = preview.bytes;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _comparisonPreviewBytes = null;
      });
    }
  }

  /// Sends the current working image to the server's lightweight background-
  /// removal endpoint and replaces the working image with the transparent
  /// PNG result. Users can then either export it as-is (Export Transparent
  /// PNG) or pick a background fill and use the normal Generate flow, which
  /// already composites a (possibly transparent) source onto the selected
  /// background color.
  Future<void> _removeBackground() async {
    final selectedImage = _selectedImage;
    if (selectedImage == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please upload a photo first.')),
      );
      return;
    }

    setState(() {
      _isRemovingBackground = true;
      _statusType = _StatusType.processing;
      _statusMessage = 'Removing background...';
    });

    try {
      final transparentBytes = await const RemotePhotoRenderService().removeBackground(
        bytes: selectedImage.bytes,
        fileName: selectedImage.name,
      );

      if (!mounted) {
        return;
      }

      final baseName = selectedImage.name.contains('.')
          ? selectedImage.name.substring(0, selectedImage.name.lastIndexOf('.'))
          : selectedImage.name;

      setState(() {
        _selectedImage = PickedFileData(
          name: '${baseName}_transparent.png',
          size: transparentBytes.length,
          bytes: transparentBytes,
        );
        _hasTransparentCutout = true;
        _isRemovingBackground = false;
        _statusType = _StatusType.success;
        _statusMessage = 'Background removed. Export as transparent PNG or choose a background fill below.';
      });

      Future<void>.microtask(_refreshComparisonPreview);
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isRemovingBackground = false;
        _statusType = _StatusType.error;
        _statusMessage = 'Background removal failed: $error';
      });
    }
  }

  void _exportTransparentPng() {
    final selectedImage = _selectedImage;
    if (selectedImage == null || !_hasTransparentCutout) {
      return;
    }

    WasmDocumentService.triggerBrowserDownload(
      bytes: selectedImage.bytes,
      fileName: selectedImage.name,
      mimeType: 'image/png',
    );
  }

  Future<void> _generatePhoto() async {
    final selectedImage = _selectedImage;
    if (selectedImage == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please upload a photo first.')),
      );
      return;
    }

    final preset = _effectivePreset;
    final isLargePreset = preset.width > 2048 || preset.height > 2048;

    setState(() {
      _isProcessing = true;
      _processingProgress = 0.12;
      _statusType = _StatusType.processing;
      _statusMessage = isLargePreset
          ? 'Rendering $_effectiveDpi DPI print-ready image...'
          : 'Preparing ${_hdMode ? 'identity-safe HD ' : ''}photo for ${preset.label}...';
    });
    _startProcessingPulse();

    // Guarantee the loading indicator has actually painted before the
    // (potentially several-second, for A2/A3 presets) heavy image work
    // starts - a flat timed delay doesn't reliably do this on its own.
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;

    try {
      if (_selectedAspectPreset == 'passport' && _outputFormat != PhotoOutputFormat.pdf) {
        final bytes = await WasmDocumentService.buildPassportPhoto(
          imageBytes: selectedImage.bytes,
          outputWidth: _effectivePreset.width,
          outputHeight: _effectivePreset.height,
          quality: _hdMode ? 92 : 84,
        );

        final outputName = _buildOutputName(selectedImage.name, _outputFormat);
        if (!mounted) {
          return;
        }

        setState(() {
          _processingProgress = 1.0;
          _isProcessing = false;
          _statusType = _StatusType.success;
          _statusMessage = 'Ready: $outputName — ${_effectivePreset.width} × ${_effectivePreset.height} px. Local WASM passport pipeline complete.';
        });
        _stopProcessingPulse();

        WasmDocumentService.triggerBrowserDownload(
          bytes: bytes,
          fileName: outputName,
          mimeType: _mimeTypeForPhotoFormat(_outputFormat),
        );
        return;
      }

      final result = await _photoResizeService.upscalePhoto(
        bytes: selectedImage.bytes,
        fileName: selectedImage.name,
        preset: _effectivePreset,
        enableHdMode: _hdMode,
        dpi: _effectiveDpi,
        backgroundColor: _selectedBackgroundColor,
        maxTargetKb: _maxTargetKb,
        aspectPresetId: _selectedAspectPreset,
        renderMode: _effectiveRenderMode,
        outputFormat: _outputFormat,
        enforceFileSizeLimit: _enforceFileSizeLimit,
        previewOnly: false,
      );

      if (!mounted) {
        return;
      }

      setState(() {
        _processingProgress = 1.0;
        _isProcessing = false;
        _statusType = _StatusType.success;
        _statusMessage =
            'Ready: ${result.outputFileName} — ${result.width} × ${result.height} px. ${result.outputLabel}';
      });
      _stopProcessingPulse();

      WasmDocumentService.triggerBrowserDownload(
        bytes: result.bytes,
        fileName: result.outputFileName,
        mimeType: _mimeTypeForPhotoFormat(_outputFormat),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }

      setState(() {
        _processingProgress = 0.0;
        _isProcessing = false;
        _statusType = _StatusType.error;
        _statusMessage = 'Unable to prepare image. Please try another file.';
      });
      _stopProcessingPulse();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Photo processing failed: $error')),
      );
    }
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    }
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  String _buildOutputName(String originalName, PhotoOutputFormat outputFormat) {
    final dotIndex = originalName.lastIndexOf('.');
    final base = dotIndex > 0 ? originalName.substring(0, dotIndex) : originalName;
    final suffix = switch (outputFormat) {
      PhotoOutputFormat.png => 'png',
      PhotoOutputFormat.pdf => 'pdf',
      PhotoOutputFormat.jpg => 'jpg',
    };
    return '${base}_passport.$suffix';
  }

  String _mimeTypeForPhotoFormat(PhotoOutputFormat outputFormat) {
    return switch (outputFormat) {
      PhotoOutputFormat.png => 'image/png',
      PhotoOutputFormat.pdf => 'application/pdf',
      PhotoOutputFormat.jpg => 'image/jpeg',
    };
  }

  List<_PlanOption> get _planOptions => [
        _PlanOption(
          id: 'lite',
          label: 'HD Lite',
          subtitle: 'Fast boost for quick passport and ID-sized images',
          priceTag: 'Starter',
          description: 'Perfect for light upscaling with a cleaner, identity-safe result.',
          features: ['Fast preview generation', 'Identity-safe enhancement', 'Portable output sizes'],
          accent: const Color(0xFF2563EB),
          icon: Icons.auto_fix_high_rounded,
        ),
        _PlanOption(
          id: 'pro',
          label: 'HD Pro',
          subtitle: 'Balanced quality and control for everyday photo work',
          priceTag: 'Recommended',
          description: 'A stronger quality lift with more refinement detail and sharper output.',
          features: ['Higher detail recovery', 'Better color balance', 'More controlled resizing'],
          accent: const Color(0xFF4F46E5),
          icon: Icons.workspace_premium_rounded,
        ),
        _PlanOption(
          id: 'team',
          label: 'HD Team',
          subtitle: 'For batch work and premium studio-style workflows',
          priceTag: 'Team',
          description: 'Ideal for more demanding output and multi-image review sessions.',
          features: ['Batch-friendly workflow', 'Premium refinement controls', 'Priority output handling'],
          accent: const Color(0xFF0F766E),
          icon: Icons.groups_rounded,
        ),
      ];

  _PlanOption _getSelectedPlan(String id) {
    return _planOptions.firstWhere(
      (plan) => plan.id == id,
      orElse: () => _planOptions[1],
    );
  }

  Future<void> _enforceAccessGate() async {
    if (!mounted) {
      return;
    }
    final allowed = await checkOneTimeToolAccessAndProceed(
      context: context,
      toolKey: FreeTrialService.hdPhotoTool,
      toolLabel: 'HD Photo Studio',
    );
    if (!mounted) {
      return;
    }
    if (!allowed) {
      Navigator.of(context).pop();
      return;
    }
    if (!_hasShownPlanDialog) {
      _showPlanSelectionDialog();
    }
  }

  Future<void> _showPlanSelectionDialog() async {
    if (!mounted || _hasShownPlanDialog) {
      return;
    }

    final selection = await showDialog<_PlanOption>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        String selectedPlanId = _selectedPlanId;
        String? hoveredPlanId;

        return Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          backgroundColor: Colors.transparent,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 720),
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFF8FBFF), Color(0xFFEFF6FF)],
              ),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: const Color(0xFFDCE9F8)),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF0F172A).withValues(alpha: 0.10),
                  blurRadius: 24,
                  offset: const Offset(0, 16),
                ),
              ],
            ),
            child: StatefulBuilder(
              builder: (context, setDialogState) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        TextButton.icon(
                          onPressed: () => Navigator.of(dialogContext).pop(null),
                          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 16),
                          label: const Text('Back'),
                          style: TextButton.styleFrom(
                            foregroundColor: const Color(0xFF0F172A),
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () => Navigator.of(dialogContext).pop(null),
                          child: const Text('Skip'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Choose your HD Photo plan',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Pick a plan to tailor your enhancement experience and keep the image workflow moving.',
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.55,
                        color: Color(0xFF475569),
                      ),
                    ),
                    const SizedBox(height: 16),
                    ..._planOptions.map((plan) {
                      final isSelected = plan.id == selectedPlanId;
                      final isHovered = hoveredPlanId == plan.id;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          onEnter: (_) => setDialogState(() => hoveredPlanId = plan.id),
                          onExit: (_) => setDialogState(() => hoveredPlanId = null),
                          child: GestureDetector(
                            onTap: () {
                              setDialogState(() => selectedPlanId = plan.id);
                              setState(() {
                                _selectedPlanId = plan.id;
                              });
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              transform: Matrix4.identity()..scale(isHovered ? 1.01 : 1.0),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: isSelected ? plan.accent : const Color(0xFFE2E8F0),
                                  width: isSelected ? 2.2 : 1.1,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFF0F172A).withValues(alpha: 0.05),
                                    blurRadius: 18,
                                    offset: const Offset(0, 8),
                                  ),
                                ],
                              ),
                              padding: const EdgeInsets.all(14),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      color: plan.accent.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Icon(plan.icon, color: plan.accent, size: 22),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Text(
                                              plan.label,
                                              style: const TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w800,
                                                color: Color(0xFF0F172A),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                              decoration: BoxDecoration(
                                                color: plan.accent.withValues(alpha: 0.12),
                                                borderRadius: BorderRadius.circular(999),
                                              ),
                                              child: Text(
                                                plan.priceTag,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w800,
                                                  color: plan.accent,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          plan.subtitle,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFF475569),
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          plan.description,
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            height: 1.5,
                                            color: Color(0xFF64748B),
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: plan.features
                                              .map(
                                                (feature) => Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFF8FAFC),
                                                    borderRadius: BorderRadius.circular(999),
                                                  ),
                                                  child: Text(
                                                    feature,
                                                    style: const TextStyle(
                                                      fontSize: 11.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: Color(0xFF334155),
                                                    ),
                                                  ),
                                                ),
                                              )
                                              .toList(),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Container(
                                    width: 24,
                                    height: 24,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: isSelected ? plan.accent : const Color(0xFFCBD5E1),
                                        width: 2,
                                      ),
                                      color: isSelected ? plan.accent : Colors.white,
                                    ),
                                    child: isSelected
                                        ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
                                        : null,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        gradient: const LinearGradient(
                          colors: [Color(0xFF2563EB), Color(0xFF4F46E5)],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF2563EB).withValues(alpha: 0.24),
                            blurRadius: 16,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () {
                            final chosenPlan = _planOptions.firstWhere(
                              (plan) => plan.id == selectedPlanId,
                              orElse: () => _planOptions[1],
                            );
                            setState(() {
                              _selectedPlanId = chosenPlan.id;
                            });
                            Navigator.of(dialogContext).pop(chosenPlan);
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            alignment: Alignment.center,
                            child: const Text(
                              'Try Pro for Free',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );

    if (!mounted) {
      return;
    }

    setState(() {
      _hasShownPlanDialog = true;
      if (selection != null) {
        _selectedPlanId = selection.id;
        _statusType = _StatusType.idle;
        _statusMessage = 'Selected ${selection.label}. Continue with your enhancement workflow.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => closeToolWorkspace(context),
        ),
        title: Text(widget.initialMode == PhotoWorkspaceMode.poster
            ? 'Poster Workspace'
            : 'HD Photo Workspace'),
        backgroundColor: const Color(0xFF0E3A66),
        foregroundColor: Colors.white,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        titleTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w800,
        ),
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFF6FAFF), Color(0xFFEAF2FF)],
          ),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 920),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _panel(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEAF2FF),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(
                              Icons.high_quality_rounded,
                              color: Color(0xFF0E3A66),
                              size: 26,
                            ),
                          ),
                          const SizedBox(width: 14),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Identity-Preserving HD Photo & Poster Studio',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                    height: 1.25,
                                  ),
                                ),
                                SizedBox(height: 6),
                                Text(
                                  'Upload a photo, choose a poster or photo preset, and generate a conservative HD export without changing facial identity.',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    height: 1.55,
                                    color: Color(0xFF475569),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    _panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Choose Enhancement Mode',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 10),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: _planOptions.map((plan) {
                                final isSelected = _selectedPlanId == plan.id;
                                return Padding(
                                  padding: const EdgeInsets.only(right: 10),
                                  child: OutlinedButton.icon(
                                    onPressed: _isProcessing
                                        ? null
                                        : () {
                                            setState(() {
                                              _selectedPlanId = plan.id;
                                              _statusType = _StatusType.idle;
                                              _statusMessage = 'Selected ${plan.label}. Continue with your enhancement workflow.';
                                            });
                                          },
                                    icon: Icon(plan.icon, size: 18),
                                    label: Text(plan.label),
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                                      foregroundColor: isSelected ? Colors.white : plan.accent,
                                      backgroundColor: isSelected ? plan.accent : Colors.white,
                                      side: BorderSide(color: plan.accent, width: isSelected ? 2 : 1.2),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            _getSelectedPlan(_selectedPlanId).description,
                            style: const TextStyle(
                              fontSize: 12.5,
                              height: 1.45,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    _panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Source Photo',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 10),
                          if (_selectedImage == null)
                            InkWell(
                              key: _dropZoneKey,
                              onTap: _isProcessing ? null : _pickImage,
                              onHover: (hovering) {
                                if (!kIsWeb || _isProcessing) {
                                  return;
                                }
                                setState(() {
                                  _isDragOver = hovering;
                                });
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
                                decoration: BoxDecoration(
                                  color: _isDragOver ? const Color(0xFFEAF2FF) : const Color(0xFFF8FBFF),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: _isDragOver ? const Color(0xFF0E3A66) : const Color(0xFFB8D0ED),
                                    width: _isDragOver ? 2 : 1,
                                  ),
                                ),
                                child: const Column(
                                  children: [
                                    Icon(
                                      Icons.cloud_upload_outlined,
                                      size: 34,
                                      color: Color(0xFF0E3A66),
                                    ),
                                    SizedBox(height: 10),
                                    Text(
                                      'Drag & drop your image here',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                    SizedBox(height: 2),
                                    Text(
                                      'or click Upload Photo',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                    SizedBox(height: 6),
                                    Text(
                                      'Supported: JPG, PNG, WEBP, BMP',
                                      style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          else
                            _SelectedImageSummary(file: _selectedImage!),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              ElevatedButton.icon(
                                onPressed: _isProcessing ? null : _pickImage,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF0E3A66),
                                  foregroundColor: Colors.white,
                                ),
                                icon: const Icon(Icons.upload_file_rounded),
                                label: const Text('Upload Photo'),
                              ),
                              if (_selectedImage != null)
                                OutlinedButton.icon(
                                  onPressed: _isProcessing
                                      ? null
                                      : () {
                                          setState(() {
                                            _selectedImage = null;
                                            _statusType = _StatusType.idle;
                                            _statusMessage =
                                                'Image cleared. Upload a new photo to continue.';
                                          });
                                        },
                                  icon: const Icon(Icons.delete_outline_rounded),
                                  label: const Text('Clear'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    _panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEEF2FF),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(Icons.share_rounded, color: Color(0xFF4F46E5), size: 18),
                              ),
                              const SizedBox(width: 10),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Social Media Auto-Resizer',
                                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                                    ),
                                    Text(
                                      'Tap a platform to apply the correct size and export instantly.',
                                      style: TextStyle(fontSize: 12, color: Color(0xFF64748B), height: 1.4),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: _socialPlatformDefs.map((platform) {
                              final isActive = _activeSocialPresetId == platform.presetId;
                              return GestureDetector(
                                onTap: _isProcessing ? null : () => _applySocialPreset(platform.presetId),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 150),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                  decoration: BoxDecoration(
                                    color: isActive ? platform.color.withValues(alpha: 0.12) : Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: isActive ? platform.color : const Color(0xFFD8E5F5),
                                      width: isActive ? 1.8 : 1.0,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 28,
                                        height: 28,
                                        decoration: BoxDecoration(
                                          color: platform.color.withValues(alpha: 0.15),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Icon(platform.icon, color: platform.color, size: 16),
                                      ),
                                      const SizedBox(width: 8),
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            platform.label,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
                                              color: isActive ? platform.color : const Color(0xFF0F172A),
                                            ),
                                          ),
                                          Text(
                                            platform.dimensions,
                                            style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                                          ),
                                        ],
                                      ),
                                      if (isActive) ...[const SizedBox(width: 6), Icon(Icons.bolt_rounded, color: platform.color, size: 14)],
                                    ],
                                  ),
                                ),
                              );
                            }).toList(growable: false),
                          ),
                          if (_activeSocialPresetId != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Text(
                                _selectedImage != null
                                    ? 'Generating export for ${_socialPlatformDefs.firstWhere((p) => p.presetId == _activeSocialPresetId, orElse: () => _socialPlatformDefs.first).label}…'
                                    : 'Preset locked. Upload an image above to export.',
                                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontStyle: FontStyle.italic),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    _panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Output Size',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 10),
                          DropdownButtonFormField<String>(
                            value: _selectedWorkspacePresetId,
                            items: _workspacePresetOptions
                                .map(
                                  (option) => DropdownMenuItem<String>(
                                    value: option.id,
                                    child: Text(option.label),
                                  ),
                                )
                                .toList(growable: false),
                            onChanged: _isProcessing
                                ? null
                                : (presetId) {
                                    if (presetId == null) return;
                                    _applyWorkspacePreset(presetId);
                                  },
                            decoration: const InputDecoration(
                              labelText: 'Workspace preset',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (_isCustomWorkspacePreset) ...[
                            const Text(
                              'Custom Dimensions (px)',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: TextFormField(
                                    key: ValueKey('custom-width-$_customWidth'),
                                    initialValue: _customWidth.toString(),
                                    enabled: !_isProcessing,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                                    decoration: const InputDecoration(
                                      labelText: 'Width',
                                      border: OutlineInputBorder(),
                                    ),
                                    onChanged: (value) {
                                      final parsed = int.tryParse(value);
                                      if (parsed != null) {
                                        _updateCustomDimension(width: parsed);
                                      }
                                    },
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextFormField(
                                    key: ValueKey('custom-height-$_customHeight'),
                                    initialValue: _customHeight.toString(),
                                    enabled: !_isProcessing,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                                    decoration: const InputDecoration(
                                      labelText: 'Height',
                                      border: OutlineInputBorder(),
                                    ),
                                    onChanged: (value) {
                                      final parsed = int.tryParse(value);
                                      if (parsed != null) {
                                        _updateCustomDimension(height: parsed);
                                      }
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: PhotoResizeService.presets.take(6).map((preset) {
                                return OutlinedButton(
                                  onPressed: _isProcessing
                                      ? null
                                      : () {
                                          _applyCustomDimensionSeed(preset);
                                          Future<void>.microtask(_refreshComparisonPreview);
                                        },
                                  child: Text('${preset.width}x${preset.height}'),
                                );
                              }).toList(growable: false),
                            ),
                            const SizedBox(height: 12),
                            DropdownButtonFormField<String>(
                              value: _selectedAspectPreset,
                              items: const [
                                DropdownMenuItem(value: 'passport', child: Text('3.5cm x 4.5cm (Passport)')),
                                DropdownMenuItem(value: 'visa', child: Text('2 x 2 inch (Visa / Universal)')),
                                DropdownMenuItem(value: 'square', child: Text('1:1 Square / Stamp')),
                                DropdownMenuItem(value: 'poster', child: Text('Poster (A-series / Banner)')),
                              ],
                              onChanged: _isProcessing
                                  ? null
                                  : (value) {
                                      if (value == null) return;
                                      setState(() {
                                        _selectedAspectPreset = value;
                                        _selectedWorkspacePresetId = 'custom';
                                        _syncTargetSizeRange(resetToDefault: true);
                                      });
                                      Future<void>.microtask(_refreshComparisonPreview);
                                    },
                              decoration: const InputDecoration(
                                labelText: 'Aspect ratio preset',
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 12),
                          ] else ...[
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF8FBFF),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: const Color(0xFFD8E5F5)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _selectedWorkspacePreset.description,
                                    style: const TextStyle(fontSize: 13, height: 1.45, color: Color(0xFF475569)),
                                  ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      _lockedSpecChip('Resolution', '${_selectedPreset.width} × ${_selectedPreset.height}px'),
                                      _lockedSpecChip('Aspect', _selectedWorkspacePreset.aspectLabel),
                                      _lockedSpecChip('DPI', _effectiveDpi),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextButton.icon(
                              onPressed: _isProcessing
                                  ? null
                                  : () {
                                      _applyWorkspacePreset('custom');
                                    },
                              icon: const Icon(Icons.tune_rounded),
                              label: const Text('Switch to Custom'),
                            ),
                            const SizedBox(height: 12),
                          ],
                          SwitchListTile.adaptive(
                            value: _isPrintMode,
                            onChanged: _isProcessing
                                ? null
                                : (value) {
                                    setState(() {
                                      _isPrintMode = value;
                                    });
                                    Future<void>.microtask(_refreshComparisonPreview);
                                  },
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Print Mode (300 DPI)'),
                            subtitle: Text(
                              _isPrintMode
                                  ? 'Enabled for high-resolution print output.'
                                  : 'Web mode enabled for browser-friendly output.',
                            ),
                          ),
                          if (!_isPrintMode) ...[
                            const SizedBox(height: 10),
                            DropdownButtonFormField<String>(
                              value: _webModeDpi,
                              items: PhotoResizeService.webDpiOptions
                                  .map((dpi) => DropdownMenuItem(value: dpi, child: Text('Web $dpi DPI')))
                                  .toList(growable: false),
                              onChanged: _isProcessing
                                  ? null
                                  : (value) {
                                      if (value == null) return;
                                      setState(() {
                                        _webModeDpi = value;
                                      });
                                      Future<void>.microtask(_refreshComparisonPreview);
                                    },
                              decoration: const InputDecoration(
                                labelText: 'Web Mode DPI',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          DropdownButtonFormField<PhotoOutputFormat>(
                            value: _outputFormat,
                            items: const [
                              DropdownMenuItem(value: PhotoOutputFormat.jpg, child: Text('JPG Export')),
                              DropdownMenuItem(value: PhotoOutputFormat.png, child: Text('PNG Export')),
                              DropdownMenuItem(value: PhotoOutputFormat.pdf, child: Text('Print-Ready PDF Export')),
                            ],
                            onChanged: _isProcessing
                                ? null
                                : (value) {
                                    if (value == null) return;
                                    setState(() {
                                      _outputFormat = value;
                                    });
                                    Future<void>.microtask(_refreshComparisonPreview);
                                  },
                            decoration: const InputDecoration(
                              labelText: 'Output format',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: (_isProcessing || _isRemovingBackground || _selectedImage == null)
                                  ? null
                                  : _removeBackground,
                              icon: Icon(_isRemovingBackground ? Icons.hourglass_top_rounded : Icons.auto_fix_high_rounded),
                              label: Text(_isRemovingBackground ? 'Removing background...' : 'Remove Background / Transparent Cutout'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF0F766E),
                                side: const BorderSide(color: Color(0xFF0F766E), width: 1.5),
                                padding: const EdgeInsets.symmetric(vertical: 12),
                              ),
                            ),
                          ),
                          if (_hasTransparentCutout) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Background removed - pick a fill below to composite it, or export the transparent PNG directly.',
                              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                            ),
                          ],
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                            value: _selectedBackgroundColor,
                            items: const [
                              DropdownMenuItem(value: '#FFFFFF', child: Text('Plain White #FFFFFF')),
                              DropdownMenuItem(value: '#E0F2FE', child: Text('Light Blue #E0F2FE')),
                            ],
                            onChanged: _isProcessing
                                ? null
                                : (value) {
                                    if (value == null) return;
                                    setState(() {
                                      _selectedBackgroundColor = value;
                                    });
                                    Future<void>.microtask(_refreshComparisonPreview);
                                  },
                            decoration: const InputDecoration(
                              labelText: 'Background fill',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 12),
                          SwitchListTile.adaptive(
                            value: _enforceFileSizeLimit,
                            onChanged: _isProcessing
                                ? null
                                : (value) {
                                    setState(() {
                                      _enforceFileSizeLimit = value;
                                    });
                                    Future<void>.microtask(_refreshComparisonPreview);
                                  },
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Compress to portal-safe output'),
                            subtitle: const Text('Keeps the export under the selected file-size target where possible.'),
                          ),
                          if (_enforceFileSizeLimit) ...[
                            const SizedBox(height: 4),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Expanded(child: Text('Target file size')),
                                    Text('≤ $_targetSizeLabel', style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF0E3A66))),
                                  ],
                                ),
                                Slider(
                                  value: _maxTargetKb.toDouble(),
                                  min: _activeTargetRange.min.toDouble(),
                                  max: _activeTargetRange.max.toDouble(),
                                  divisions: ((_activeTargetRange.max - _activeTargetRange.min) ~/ 50).clamp(1, 100),
                                  label: _targetSizeLabel,
                                  onChanged: _isProcessing ? null : (value) {
                                    setState(() { _maxTargetKb = value.round(); });
                                    Future<void>.microtask(_refreshComparisonPreview);
                                  },
                                ),
                                Text(
                                  _isPosterModeActive
                                      ? 'Poster mode target range: 500KB to 2MB for better print and text clarity.'
                                      : 'Passport/compliance target range: 50KB to 100KB for portal-safe uploads.',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 8),
                          SwitchListTile.adaptive(
                            value: _hdMode,
                            onChanged: _isProcessing
                                ? null
                                : (value) {
                                    setState(() {
                                      _hdMode = value;
                                    });
                                    Future<void>.microtask(_refreshComparisonPreview);
                                  },
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Identity-Safe HD Mode'),
                            subtitle: const Text(
                              'Uses mild upscaling and color correction only. No face replacement, no aggressive AI restoration.',
                            ),
                          ),
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FBFF),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: const Color(0xFFD8E5F5)),
                            ),
                            child: Text(
                              'Selected output: ${_effectivePreset.width} \u00d7 ${_effectivePreset.height} px  \u00b7  ${_isPrintMode ? 'Print 300 DPI' : 'Web ${_webModeDpi} DPI'}  \u00b7  Format: ${_outputFormat.name.toUpperCase()}  \u00b7  Live preview max side: 1920px',
                              style: const TextStyle(
                                fontSize: 13,
                                height: 1.45,
                                color: Color(0xFF475569),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    _panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Before / After Comparison',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 10),
                          if (_selectedImage != null)
                            Container(
                              height: 280,
                              decoration: BoxDecoration(
                                color: const Color(0xFFF8FBFF),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: const Color(0xFFD8E5F5)),
                              ),
                              child: Stack(
                                children: [
                                  Positioned.fill(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(16),
                                      child: Image.memory(
                                        _selectedImage!.bytes,
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                  ),
                                  if (_comparisonPreviewBytes != null)
                                    Positioned.fill(
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(16),
                                        child: FractionallySizedBox(
                                          widthFactor: _comparisonPosition,
                                          alignment: Alignment.centerLeft,
                                          child: Image.memory(
                                            _comparisonPreviewBytes!,
                                            fit: BoxFit.cover,
                                          ),
                                        ),
                                      ),
                                    ),
                                  Positioned.fill(
                                    child: SliderTheme(
                                      data: const SliderThemeData(
                                        thumbShape: RoundSliderThumbShape(enabledThumbRadius: 10),
                                        overlayShape: RoundSliderOverlayShape(overlayRadius: 14),
                                      ),
                                      child: Slider(
                                        value: _comparisonPosition,
                                        onChanged: (value) {
                                          setState(() {
                                            _comparisonPosition = value;
                                          });
                                        },
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    left: 16,
                                    bottom: 16,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(alpha: 0.6),
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                      child: const Text('Enhanced view', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF8FBFF),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: const Color(0xFFD8E5F5)),
                              ),
                              child: const Text('Upload an image to preview the before/after comparison slider.', style: TextStyle(fontSize: 13, color: Color(0xFF64748B))),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    _panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Create Output',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: _isProcessing ? null : _generatePhoto,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF0E3A66),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                    vertical: 14),
                              ),
                              icon: Icon(_isProcessing ? Icons.hourglass_top_rounded : Icons.high_quality_rounded),
                              label: Text(_isProcessing ? 'Processing...' : 'Generate Poster / Photo Output'),
                            ),
                          ),
                          if (_hasTransparentCutout) ...[
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: _isProcessing ? null : _exportTransparentPng,
                                icon: const Icon(Icons.layers_clear_rounded),
                                label: const Text('Export Transparent PNG'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFF0F766E),
                                  side: const BorderSide(color: Color(0xFF0F766E), width: 1.5),
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                ),
                              ),
                            ),
                          ],
                          if (_isProcessing) ...[
                            const SizedBox(height: 10),
                            LinearProgressIndicator(
                              value: _processingProgress <= 0 ? null : _processingProgress,
                              backgroundColor: Color(0xFFD8E5F5),
                              color: Color(0xFF0E3A66),
                            ),
                          ],
                          const SizedBox(height: 10),
                          _StatusRow(message: _statusMessage, type: _statusType),
                          if (_selectedImage != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              'File size: ${_formatBytes(_selectedImage!.size)}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF64748B),
                              ),
                            ),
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
      ),
    );
  }

  Widget _panel({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFD8E5F5)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.05),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: child,
    );
  }
}

class _PlanOption {
  const _PlanOption({
    required this.id,
    required this.label,
    required this.subtitle,
    required this.priceTag,
    required this.description,
    required this.features,
    required this.accent,
    required this.icon,
  });

  final String id;
  final String label;
  final String subtitle;
  final String priceTag;
  final String description;
  final List<String> features;
  final Color accent;
  final IconData icon;
}

class _TargetKbRange {
  final int min;
  final int max;
  final int defaultValue;

  const _TargetKbRange({
    required this.min,
    required this.max,
    required this.defaultValue,
  });
}

class _WorkspacePresetOption {
  final String id;
  final String label;
  final String description;
  final String presetId;
  final String aspectPresetId;
  final String aspectLabel;
  final String dpi;
  final bool isCustom;

  const _WorkspacePresetOption({
    required this.id,
    required this.label,
    required this.description,
    required this.presetId,
    required this.aspectPresetId,
    required this.aspectLabel,
    required this.dpi,
    required this.isCustom,
  });
}

const List<_WorkspacePresetOption> _workspacePresetOptions = [
  _WorkspacePresetOption(
    id: 'poster_a2',
    label: 'Very Big Size (Banner/A2) - 4960 x 7016',
    description: 'Poster generator preset for large-format A2 banner output at print resolution.',
    presetId: 'poster_a2',
    aspectPresetId: 'poster',
    aspectLabel: 'A2 Poster',
    dpi: '300',
    isCustom: false,
  ),
  _WorkspacePresetOption(
    id: 'poster_a3',
    label: 'Medium Size (Standard Poster/A3) - 3508 x 4960',
    description: 'Poster generator preset for A3 medium print composition.',
    presetId: 'poster_a3',
    aspectPresetId: 'poster',
    aspectLabel: 'A3 Poster',
    dpi: '300',
    isCustom: false,
  ),
  _WorkspacePresetOption(
    id: 'poster_a4',
    label: 'Small Size (Flyer/A4) - 2480 x 3508',
    description: 'Poster generator preset for A4 flyer-ready output.',
    presetId: 'poster_a4',
    aspectPresetId: 'poster',
    aspectLabel: 'A4 Flyer',
    dpi: '300',
    isCustom: false,
  ),
  _WorkspacePresetOption(
    id: 'poster_passport',
    label: 'Very Small Size (Passport/ID) - 413 x 531',
    description: 'Compact passport/ID output with the approved 413 x 531 dimensions.',
    presetId: 'passport',
    aspectPresetId: 'passport',
    aspectLabel: 'Passport / ID',
    dpi: '300',
    isCustom: false,
  ),
  _WorkspacePresetOption(
    id: 'passport_photo',
    label: 'Passport Photo (3.5cm x 4.5cm)',
    description: 'Locks the workspace to 413 × 531 px at 300 DPI with the correct passport aspect ratio.',
    presetId: 'passport',
    aspectPresetId: 'passport',
    aspectLabel: 'Passport 3.5cm × 4.5cm',
    dpi: '300',
    isCustom: false,
  ),
  _WorkspacePresetOption(
    id: 'profile_hd',
    label: 'Profile HD (1080 x 1080)',
    description: 'Locks the workspace to a square 1080 × 1080 profile output for portal and social use.',
    presetId: 'profile_hd',
    aspectPresetId: 'square',
    aspectLabel: '1:1 Square',
    dpi: '300',
    isCustom: false,
  ),
  _WorkspacePresetOption(
    id: 'custom',
    label: 'Custom',
    description: 'Unlock manual target size, aspect ratio, and DPI selection.',
    presetId: 'passport',
    aspectPresetId: 'passport',
    aspectLabel: 'Custom',
    dpi: '300',
    isCustom: true,
  ),
];

const List<_WorkspacePresetOption> _socialWorkspacePresets = [
  _WorkspacePresetOption(
    id: 'ig_post',
    label: 'Instagram Post (1080 x 1080)',
    description: 'Square 1:1 format for Instagram feed posts.',
    presetId: 'ig_post',
    aspectPresetId: 'square',
    aspectLabel: '1:1 Square',
    dpi: '150',
    isCustom: false,
  ),
  _WorkspacePresetOption(
    id: 'ig_story',
    label: 'Instagram Story / Reel (1080 x 1920)',
    description: '9:16 portrait format for Stories and Reels.',
    presetId: 'ig_story',
    aspectPresetId: 'poster',
    aspectLabel: '9:16 Portrait',
    dpi: '150',
    isCustom: false,
  ),
  _WorkspacePresetOption(
    id: 'yt_thumb',
    label: 'YouTube Thumbnail (1280 x 720)',
    description: '16:9 landscape for YouTube video thumbnails.',
    presetId: 'yt_thumb',
    aspectPresetId: 'poster',
    aspectLabel: '16:9 Landscape',
    dpi: '150',
    isCustom: false,
  ),
  _WorkspacePresetOption(
    id: 'li_banner',
    label: 'LinkedIn Banner (1584 x 396)',
    description: 'Wide banner for LinkedIn profile background.',
    presetId: 'li_banner',
    aspectPresetId: 'poster',
    aspectLabel: '4:1 Banner',
    dpi: '150',
    isCustom: false,
  ),
  _WorkspacePresetOption(
    id: 'fb_cover',
    label: 'Facebook Cover (820 x 312)',
    description: 'Facebook page or profile cover photo.',
    presetId: 'fb_cover',
    aspectPresetId: 'poster',
    aspectLabel: 'Cover',
    dpi: '150',
    isCustom: false,
  ),
  _WorkspacePresetOption(
    id: 'tw_header',
    label: 'X / Twitter Header (1500 x 500)',
    description: '3:1 header banner for X / Twitter profiles.',
    presetId: 'tw_header',
    aspectPresetId: 'poster',
    aspectLabel: '3:1 Banner',
    dpi: '150',
    isCustom: false,
  ),
];

class _SocialPlatformDef {
  final String label;
  final String presetId;
  final String dimensions;
  final IconData icon;
  final Color color;

  const _SocialPlatformDef({
    required this.label,
    required this.presetId,
    required this.dimensions,
    required this.icon,
    required this.color,
  });
}

const List<_SocialPlatformDef> _socialPlatformDefs = [
  _SocialPlatformDef(
    label: 'Instagram Post',
    presetId: 'ig_post',
    dimensions: '1080 × 1080',
    icon: Icons.photo_camera_rounded,
    color: Color(0xFFE1306C),
  ),
  _SocialPlatformDef(
    label: 'Instagram Story',
    presetId: 'ig_story',
    dimensions: '1080 × 1920',
    icon: Icons.smartphone_rounded,
    color: Color(0xFFC13584),
  ),
  _SocialPlatformDef(
    label: 'YouTube Thumb',
    presetId: 'yt_thumb',
    dimensions: '1280 × 720',
    icon: Icons.play_circle_filled_rounded,
    color: Color(0xFFFF0000),
  ),
  _SocialPlatformDef(
    label: 'LinkedIn Banner',
    presetId: 'li_banner',
    dimensions: '1584 × 396',
    icon: Icons.business_center_rounded,
    color: Color(0xFF0A66C2),
  ),
  _SocialPlatformDef(
    label: 'Facebook Cover',
    presetId: 'fb_cover',
    dimensions: '820 × 312',
    icon: Icons.people_rounded,
    color: Color(0xFF1877F2),
  ),
  _SocialPlatformDef(
    label: 'X / Twitter',
    presetId: 'tw_header',
    dimensions: '1500 × 500',
    icon: Icons.tag_rounded,
    color: Color(0xFF14171A),
  ),
];

enum _StatusType { idle, processing, success, error }

class _StatusRow extends StatelessWidget {
  final String message;
  final _StatusType type;

  const _StatusRow({required this.message, required this.type});

  @override
  Widget build(BuildContext context) {
    final (IconData icon, Color color, Color bg) = switch (type) {
      _StatusType.processing => (
          Icons.sync_rounded,
          const Color(0xFF0E3A66),
          const Color(0xFFEAF2FF),
        ),
      _StatusType.success => (
          Icons.check_circle_outline_rounded,
          const Color(0xFF166534),
          const Color(0xFFDCFCE7),
        ),
      _StatusType.error => (
          Icons.error_outline_rounded,
          const Color(0xFF9F1239),
          const Color(0xFFFFE4E6),
        ),
      _StatusType.idle => (
          Icons.info_outline_rounded,
          const Color(0xFF475569),
          const Color(0xFFF8FBFF),
        ),
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: color,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SelectedImageSummary extends StatelessWidget {
  final PickedFileData file;

  const _SelectedImageSummary({required this.file});

  String _formatBytes(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    }
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FBFF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFD8E5F5)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFEAF2FF),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.image_rounded, color: Color(0xFF0E3A66)),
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
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _formatBytes(file.size),
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
