import 'dart:math';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../app_state.dart';
import '../matching/matcher.dart';
import '../matching/remote_matcher.dart';
import '../models.dart';
import '../theme.dart';
import 'result_screen.dart';

class ActiveUploadScreen extends StatefulWidget {
  const ActiveUploadScreen({
    super.key,
    required this.state,
    this.photos = const [],
    required this.caseType,
    this.imagePicker,
    this.pendingPhotoCount = 0,
    this.loadPhotos,
  }) : assert(
          loadPhotos == null || pendingPhotoCount > 0,
          'pendingPhotoCount is required while loading photos',
        );

  final AppState state;
  final List<MatchPhoto> photos;
  final CaseType caseType;
  final ImagePicker? imagePicker;
  final int pendingPhotoCount;
  final Future<List<MatchPhoto>> Function()? loadPhotos;

  @override
  State<ActiveUploadScreen> createState() => _ActiveUploadScreenState();
}

class _ActiveUploadScreenState extends State<ActiveUploadScreen> {
  late final List<MatchPhoto> _photos;
  late final String _submissionId;
  MatchOutcome? _outcome;
  Object? _error;
  var _searching = false;
  var _importing = false;
  Object? _importError;
  var _validating = false;
  Object? _validationError;
  List<PhotoValidation> _validations = const [];
  var _validationGeneration = 0;

  bool get _canEdit => !_importing && !_searching && _outcome == null;
  bool get _allPhotosReady =>
      _photos.isNotEmpty &&
      _validations.length == _photos.length &&
      _validations.every((result) => result.ready);

  int? get _rejectedPhotoIndex {
    final error = _error;
    if (error is! RemoteRecognitionException) {
      return null;
    }
    final index = error.photoIndex;
    if (index == null || index < 1 || index > _photos.length) {
      return null;
    }
    return index - 1;
  }

  @override
  void initState() {
    super.initState();
    _photos = List<MatchPhoto>.of(widget.photos);
    _submissionId = _randomUuid();
    if (widget.loadPhotos != null) {
      _importing = true;
      _loadInitialPhotos();
    } else if (_photos.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _validatePhotos());
    }
  }

  Future<void> _loadInitialPhotos() async {
    try {
      final photos = await widget.loadPhotos!();
      if (!mounted) {
        return;
      }
      setState(() {
        _photos.addAll(photos.take(5));
        _importing = false;
      });
      await _validatePhotos();
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _importError = error;
        _importing = false;
      });
    }
  }

  Future<MatchPhoto> _readPhoto(XFile picked) async {
    return MatchPhoto(
      bytes: await picked.readAsBytes(),
      fileName: picked.name,
    );
  }

  Future<void> _addPhotos() async {
    final remaining = 5 - _photos.length;
    if (!_canEdit || remaining <= 0) {
      return;
    }
    final picker = widget.imagePicker ?? ImagePicker();
    final picked = remaining == 1
        ? [
            if (await picker.pickImage(
              source: ImageSource.gallery,
              imageQuality: 92,
              maxWidth: 1800,
            )
                case final photo?)
              photo,
          ]
        : await picker.pickMultiImage(
            imageQuality: 92,
            maxWidth: 1800,
            limit: remaining,
          );
    if (picked.isEmpty || !mounted) {
      return;
    }
    final additions = await Future.wait(picked.take(remaining).map(_readPhoto));
    if (!mounted) {
      return;
    }
    setState(() {
      _photos.addAll(additions);
      _clearError();
    });
    await _validatePhotos();
  }

  Future<void> _replacePhoto(int index) async {
    if (!_canEdit) {
      return;
    }
    final picked = await (widget.imagePicker ?? ImagePicker()).pickImage(
      source: ImageSource.gallery,
      imageQuality: 92,
      maxWidth: 1800,
    );
    if (picked == null || !mounted) {
      return;
    }
    final replacement = await _readPhoto(picked);
    if (!mounted) {
      return;
    }
    setState(() {
      _photos[index] = replacement;
      _clearError();
    });
    await _validatePhotos();
  }

  void _removePhoto(int index) {
    if (!_canEdit) {
      return;
    }
    setState(() {
      _photos.removeAt(index);
      _clearError();
    });
    _validatePhotos();
  }

  void _clearError() {
    _error = null;
  }

  Future<void> _validatePhotos() async {
    final generation = ++_validationGeneration;
    if (_photos.isEmpty) {
      setState(() {
        _validating = false;
        _validationError = null;
        _validations = const [];
      });
      return;
    }
    setState(() {
      _validating = true;
      _validationError = null;
      _validations = const [];
    });
    try {
      final results = await widget.state.validatePhotos(
        List<MatchPhoto>.unmodifiable(_photos),
      );
      if (!mounted || generation != _validationGeneration) {
        return;
      }
      setState(() => _validations = results);
    } on Object catch (error) {
      if (!mounted || generation != _validationGeneration) {
        return;
      }
      setState(() => _validationError = error);
    } finally {
      if (mounted && generation == _validationGeneration) {
        setState(() => _validating = false);
      }
    }
  }

  Future<void> _search() async {
    if (!_allPhotosReady || _validating || _searching) {
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
      _outcome = null;
    });
    try {
      final outcome = await widget.state.comparePhotos(
        List<MatchPhoto>.unmodifiable(_photos),
        caseType: widget.caseType,
        submissionId: _submissionId,
      );
      if (mounted) {
        setState(() => _outcome = outcome);
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = error);
      }
    } finally {
      if (mounted) {
        setState(() => _searching = false);
      }
    }
  }

  String _randomUuid() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final value =
        bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return '${value.substring(0, 8)}-'
        '${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-'
        '${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }

  void _showResult() {
    final outcome = _outcome;
    if (outcome == null || _photos.isEmpty) {
      return;
    }
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => ResultScreen(
          probe: _photos.first.bytes,
          outcome: outcome,
          connections: widget.state.connections,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final complete = _outcome != null;
    final hasError = _error != null;
    final rejectedPhotoIndex = _rejectedPhotoIndex;
    final hasPhotoError = rejectedPhotoIndex != null;
    final validationIssues =
        _validations.where((result) => !result.ready).toList();
    final hasValidationIssues = validationIssues.isNotEmpty;
    final photoCount = _photos.length;
    final photoLabel = photoCount == 1 ? '1 photo' : '$photoCount photos';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Review photos'),
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 28),
          children: [
            Center(
              child: _StatusChip(
                error: hasError || _validationError != null,
                photoError: hasPhotoError || hasValidationIssues,
                complete: complete,
                searching: _searching || _validating || _importing,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              _importing
                  ? 'Preparing your photos'
                  : _importError != null
                      ? 'Photos could not be opened'
                      : _validating
                          ? 'Checking your photos'
                          : _validationError != null
                              ? 'Photos could not be checked'
                              : hasValidationIssues
                                  ? 'Some photos need attention'
                                  : complete
                                      ? 'Your result is ready'
                                      : hasPhotoError
                                          ? 'One photo needs attention'
                                          : hasError
                                              ? 'Search status unclear'
                                              : _searching
                                                  ? 'Checking $photoLabel...'
                                                  : 'Review selected photos',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w900,
                    letterSpacing: -.4,
                  ),
            ),
            const SizedBox(height: 7),
            Text(
              _importing
                  ? 'Loading ${widget.pendingPhotoCount} selected '
                      '${widget.pendingPhotoCount == 1 ? 'photo' : 'photos'}...'
                  : _importError != null
                      ? 'Return to Home and choose the photos again.'
                      : _validating
                          ? 'Checking every photo for one clear, usable face.'
                          : _validationError != null
                              ? '${_validationError.toString()}\n\n'
                                  'Check your connection and try the photo check again.'
                              : hasValidationIssues
                                  ? 'Remove or replace each highlighted photo. '
                                      'Search will be available when every photo is ready.'
                                  : complete
                                      ? 'All $photoLabel passed validation and the remote comparison finished successfully.'
                                      : hasPhotoError
                                          ? _error.toString()
                                          : hasError
                                              ? '${_error.toString()}\n\nThe service may have received '
                                                  'your photos. Check Cases before submitting them again.'
                                              : _searching
                                                  ? 'Each photo is being validated before the remote comparison.'
                                                  : 'Remove or replace any photo before starting the search.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: brandMuted,
                height: 1.45,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 18),
            if (_importing)
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: widget.pendingPhotoCount,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: .76,
                ),
                itemBuilder: (_, index) => _ImportingPhotoCard(
                  number: index + 1,
                ),
              )
            else if (_photos.isEmpty && _importError == null)
              _EmptySelection(onAdd: _addPhotos)
            else
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: _photos.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: .76,
                ),
                itemBuilder: (context, index) {
                  return _EditablePhotoCard(
                    key: ValueKey('photo-card-$index'),
                    photo: _photos[index],
                    number: index + 1,
                    rejected: index == _rejectedPhotoIndex ||
                        (_validations.length > index &&
                            !_validations[index].ready),
                    validation: _validations.length > index
                        ? _validations[index]
                        : null,
                    validating: _validating,
                    editable: _canEdit,
                    onRemove: () => _removePhoto(index),
                    onReplace: () => _replacePhoto(index),
                  );
                },
              ),
            if (validationIssues.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (final issue in validationIssues) ...[
                _PhotoIssueBanner(issue: issue),
                const SizedBox(height: 8),
              ],
            ],
            if (_photos.isNotEmpty && _photos.length < 5 && _canEdit) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const ValueKey('add-photos-button'),
                onPressed: _addPhotos,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: Text('Add photos (${_photos.length}/5)'),
              ),
            ],
            const SizedBox(height: 18),
            if (_importing) ...[
              const ClipRRect(
                borderRadius: BorderRadius.all(Radius.circular(20)),
                child: LinearProgressIndicator(
                  minHeight: 7,
                  color: brandPurple,
                  backgroundColor: brandLavender,
                ),
              ),
            ] else if (_importError != null)
              FilledButton.icon(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back_rounded),
                label: const Text('Return to Home'),
              )
            else if (_validating) ...[
              const ClipRRect(
                borderRadius: BorderRadius.all(Radius.circular(20)),
                child: LinearProgressIndicator(
                  minHeight: 7,
                  color: brandPurple,
                  backgroundColor: brandLavender,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Checking photo quality and face count',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: brandMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ] else if (_validationError != null)
              FilledButton.icon(
                key: const ValueKey('retry-validation-button'),
                onPressed: _validatePhotos,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Check photos again'),
              )
            else if (_searching) ...[
              const ClipRRect(
                borderRadius: BorderRadius.all(Radius.circular(20)),
                child: LinearProgressIndicator(
                  minHeight: 7,
                  color: brandPurple,
                  backgroundColor: brandLavender,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Processing on the remote recognition service',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: brandMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ] else if (complete)
              FilledButton.icon(
                onPressed: _showResult,
                icon: const Icon(Icons.arrow_forward_rounded),
                label: const Text('View result'),
              )
            else if (hasError && !hasPhotoError)
              FilledButton.icon(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.home_outlined),
                label: const Text('Return to Home'),
              )
            else
              FilledButton.icon(
                key: const ValueKey('search-photos-button'),
                onPressed: _allPhotosReady ? _search : null,
                icon: Icon(
                  hasPhotoError ? Icons.refresh_rounded : Icons.search_rounded,
                ),
                label: Text(hasPhotoError ? 'Try again' : 'Search for matches'),
              ),
            if (hasPhotoError) ...[
              const SizedBox(height: 10),
              Text(
                'Photo ${rejectedPhotoIndex + 1} is highlighted. '
                'Remove or replace it, then try again.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xFFD45757),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            const SizedBox(height: 14),
            TextButton.icon(
              onPressed: _searching || _importing
                  ? null
                  : () => Navigator.pop(context),
              icon: const Icon(Icons.arrow_back_rounded),
              label: const Text('Choose different photos'),
            ),
            const SizedBox(height: 8),
            const Text(
              'Recognition and matching run on the configured remote service',
              textAlign: TextAlign.center,
              style: TextStyle(color: brandMuted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.error,
    required this.photoError,
    required this.complete,
    required this.searching,
  });

  final bool error;
  final bool photoError;
  final bool complete;
  final bool searching;

  @override
  Widget build(BuildContext context) {
    final color = error
        ? const Color(0xFFD45757)
        : complete
            ? brandGreen
            : brandPurple;
    final background = error
        ? const Color(0xFFFFEDED)
        : complete
            ? const Color(0xFFE9F9F1)
            : brandLavender;
    final icon = error
        ? Icons.error_outline_rounded
        : complete
            ? Icons.check_circle_outline_rounded
            : searching
                ? Icons.radar_rounded
                : Icons.photo_library_outlined;
    final label = error
        ? photoError
            ? 'PHOTO NEEDS ATTENTION'
            : 'SEARCH STATUS UNCLEAR'
        : complete
            ? 'SEARCH COMPLETE'
            : searching
                ? 'REMOTE SEARCH ACTIVE'
                : 'READY TO REVIEW';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 15),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w900,
              letterSpacing: .6,
            ),
          ),
        ],
      ),
    );
  }
}

class _EditablePhotoCard extends StatelessWidget {
  const _EditablePhotoCard({
    super.key,
    required this.photo,
    required this.number,
    required this.rejected,
    required this.validation,
    required this.validating,
    required this.editable,
    required this.onRemove,
    required this.onReplace,
  });

  final MatchPhoto photo;
  final int number;
  final bool rejected;
  final PhotoValidation? validation;
  final bool validating;
  final bool editable;
  final VoidCallback onRemove;
  final VoidCallback onReplace;

  @override
  Widget build(BuildContext context) {
    final borderColor = rejected ? const Color(0xFFD45757) : brandBorder;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: borderColor, width: rejected ? 2 : 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.memory(photo.bytes, fit: BoxFit.cover),
                Positioned(
                  left: 8,
                  top: 8,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                      color: rejected
                          ? const Color(0xFFD45757)
                          : brandInk.withValues(alpha: .76),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      rejected ? 'PHOTO $number • CHECK' : 'PHOTO $number',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 8,
                  bottom: 8,
                  child: _PhotoStatusBadge(
                    validating: validating,
                    validation: validation,
                  ),
                ),
                if (editable)
                  Positioned(
                    right: 5,
                    top: 5,
                    child: IconButton(
                      key: ValueKey('remove-photo-${number - 1}'),
                      tooltip: 'Remove photo $number',
                      onPressed: onRemove,
                      style: IconButton.styleFrom(
                        backgroundColor: brandInk.withValues(alpha: .74),
                        foregroundColor: Colors.white,
                        minimumSize: const Size(34, 34),
                        padding: const EdgeInsets.all(7),
                      ),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    photo.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (editable)
                  TextButton(
                    key: ValueKey('replace-photo-${number - 1}'),
                    onPressed: onReplace,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      textStyle: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    child: const Text('Replace'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PhotoStatusBadge extends StatelessWidget {
  const _PhotoStatusBadge({
    required this.validating,
    required this.validation,
  });

  final bool validating;
  final PhotoValidation? validation;

  @override
  Widget build(BuildContext context) {
    final ready = validation?.ready;
    final color = validating || ready == null
        ? brandPurple
        : ready
            ? brandGreen
            : const Color(0xFFD45757);
    final label = validating || ready == null
        ? 'CHECKING'
        : ready
            ? 'READY'
            : 'NEEDS ATTENTION';
    final icon = validating || ready == null
        ? Icons.hourglass_top_rounded
        : ready
            ? Icons.check_rounded
            : Icons.error_outline_rounded;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: Colors.white),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 8,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _PhotoIssueBanner extends StatelessWidget {
  const _PhotoIssueBanner({required this.issue});

  final PhotoValidation issue;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey('photo-issue-${issue.photoIndex - 1}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFEDED),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFF4B8B8)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: Color(0xFFD45757),
            size: 20,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Photo ${issue.photoIndex} needs attention',
                  style: const TextStyle(
                    color: Color(0xFF9B3333),
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  issue.guidance,
                  style: const TextStyle(
                    color: Color(0xFF9B3333),
                    fontSize: 11,
                    height: 1.35,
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

class _ImportingPhotoCard extends StatelessWidget {
  const _ImportingPhotoCard({required this.number});

  final int number;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey('importing-photo-${number - 1}'),
      decoration: BoxDecoration(
        color: brandSurfaceStrong,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: brandBorder),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          const SizedBox(height: 12),
          Text(
            'Opening photo $number',
            style: const TextStyle(
              color: brandMuted,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptySelection extends StatelessWidget {
  const _EmptySelection({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 26),
      decoration: BoxDecoration(
        color: brandLavender,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: brandBorder),
      ),
      child: Column(
        children: [
          const Icon(
            Icons.add_photo_alternate_outlined,
            color: brandPurple,
            size: 36,
          ),
          const SizedBox(height: 12),
          const Text(
            'Add at least one photo',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 6),
          const Text(
            'You can add up to five clear photos of the same person.',
            textAlign: TextAlign.center,
            style: TextStyle(color: brandMuted, height: 1.4),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            key: const ValueKey('add-photos-empty-button'),
            onPressed: onAdd,
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('Add photos'),
          ),
        ],
      ),
    );
  }
}
