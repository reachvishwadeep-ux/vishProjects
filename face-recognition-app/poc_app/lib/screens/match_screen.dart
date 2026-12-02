import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../app_state.dart';
import '../matching/matcher.dart';
import '../models.dart';
import '../theme.dart';
import 'active_upload_screen.dart';

class MatchScreen extends StatefulWidget {
  const MatchScreen({
    super.key,
    required this.state,
    this.imagePicker,
  });

  final AppState state;
  final ImagePicker? imagePicker;

  @override
  State<MatchScreen> createState() => _MatchScreenState();
}

class _MatchScreenState extends State<MatchScreen> {
  CaseType _caseType = CaseType.missing;
  var _pickingPhotos = false;

  AppState get state => widget.state;
  bool get _isLooking => _caseType == CaseType.missing;

  Future<void> _pickGallery(BuildContext context) async {
    if (_pickingPhotos) {
      return;
    }
    setState(() => _pickingPhotos = true);
    try {
      final picked = await (widget.imagePicker ?? ImagePicker()).pickMultiImage(
        imageQuality: 92,
        maxWidth: 1800,
        limit: 5,
      );
      if (picked.isEmpty || !context.mounted) {
        return;
      }
      await _openPicked(context, picked);
    } finally {
      if (mounted) {
        setState(() => _pickingPhotos = false);
      }
    }
  }

  Future<void> _pickCamera(BuildContext context) async {
    if (_pickingPhotos) {
      return;
    }
    setState(() => _pickingPhotos = true);
    try {
      final picked = await (widget.imagePicker ?? ImagePicker()).pickImage(
        source: ImageSource.camera,
        imageQuality: 92,
        maxWidth: 1800,
      );
      if (picked == null || !context.mounted) {
        return;
      }
      await _openPicked(context, [picked]);
    } finally {
      if (mounted) {
        setState(() => _pickingPhotos = false);
      }
    }
  }

  Future<void> _openPicked(
    BuildContext context,
    List<XFile> picked,
  ) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ActiveUploadScreen(
          state: state,
          pendingPhotoCount: picked.length,
          loadPhotos: () => Future.wait(
            picked.map(
              (photo) async => MatchPhoto(
                bytes: await photo.readAsBytes(),
                fileName: photo.name,
              ),
            ),
          ),
          caseType: _caseType,
        ),
      ),
    );
  }

  void _showHowItWorks(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => const Padding(
        padding: EdgeInsets.fromLTRB(24, 4, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'How remote matching works',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
            ),
            SizedBox(height: 12),
            Text(
              'Choose up to five photos of the same person. ReuniteNow checks every photo before searching the opposite repository.',
              style: TextStyle(color: brandMuted, height: 1.5),
            ),
            SizedBox(height: 12),
            Text(
              'Possible matches require human review. Contact details are not shared automatically.',
              style: TextStyle(color: brandMuted, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 112),
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  gradient: brandGradient,
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x3D7057F5),
                      blurRadius: 14,
                      offset: Offset(0, 5),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.join_inner_rounded,
                  color: Colors.white,
                  size: 22,
                ),
              ),
              const SizedBox(width: 11),
              const Text(
                'ReuniteNow',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -.4,
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'How it works',
                onPressed: () => _showHowItWorks(context),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: brandPurple,
                  side: const BorderSide(color: brandBorder),
                ),
                icon: const Icon(Icons.help_outline_rounded, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 22),
          Container(
            key: const ValueKey('home-hero-card'),
            padding: const EdgeInsets.fromLTRB(22, 16, 22, 17),
            decoration: BoxDecoration(
              gradient: brandGradient,
              borderRadius: BorderRadius.circular(26),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x367057F5),
                  blurRadius: 28,
                  offset: Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(
                  width: double.infinity,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Missing Person Search',
                      maxLines: 1,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        height: 1.05,
                        letterSpacing: -.5,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'This app supports the search for missing people by '
                  'comparing uploaded photos of missing and found individuals. '
                  'It highlights any potential matches with a confidence score '
                  'and helps connect the people who submitted the photos.',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: .82),
                    height: 1.3,
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'What are you here to do?',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _IntentCard(
                  icon: Icons.search_rounded,
                  label: 'I’m looking for someone',
                  selected: _isLooking,
                  onTap: () {
                    setState(() => _caseType = CaseType.missing);
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _IntentCard(
                  icon: Icons.person_pin_circle_outlined,
                  label: 'I found someone',
                  selected: !_isLooking,
                  onTap: () {
                    setState(() => _caseType = CaseType.found);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: GestureDetector(
                onTap: state.matching || _pickingPhotos
                    ? null
                    : () => _pickGallery(context),
                child: CustomPaint(
                  foregroundPainter: const _DashedBorderPainter(),
                  child: Container(
                    key: const ValueKey('photo-upload-card'),
                    constraints: const BoxConstraints(minHeight: 174),
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: brandSoftGradient,
                      borderRadius: BorderRadius.circular(19),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 58,
                          height: 58,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            border: Border.all(color: brandBorder),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x1F7057F5),
                                blurRadius: 16,
                                offset: Offset(0, 6),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.add_photo_alternate_outlined,
                            color: brandPurple,
                            size: 27,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _isLooking
                              ? 'Add 1–5 photos of the missing person'
                              : 'Add 1–5 photos of the person found',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Single Clear Face',
                          style: TextStyle(
                            color: brandMuted,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          _GradientButton(
            onPressed: state.matching || _pickingPhotos
                ? null
                : () => _pickGallery(context),
            icon: Icons.photo_library_outlined,
            label: _pickingPhotos
                ? 'Opening selected photos...'
                : 'Choose up to 5 from Gallery',
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: state.matching || _pickingPhotos
                  ? null
                  : () => _pickCamera(context),
              icon: const Icon(Icons.camera_alt_outlined, size: 19),
              label: const Text('Take a photo'),
            ),
          ),
          const SizedBox(height: 12),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.tips_and_updates_outlined, color: brandPurple),
                  SizedBox(width: 11),
                  Expanded(
                    child: Text(
                      'For reliable matching, use sharp, well-lit photos with one person, an unobstructed face, and different angles. A simple background can help face detection, but the face quality matters most.',
                      style: TextStyle(
                        color: brandMuted,
                        height: 1.45,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _IntentCard extends StatelessWidget {
  const _IntentCard({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 96,
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: selected ? brandLavender : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected ? brandPurple : brandBorder,
              width: selected ? 1.6 : 1,
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x12382E64),
                blurRadius: 14,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: selected ? brandPurple : brandSurfaceStrong,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  icon,
                  color: selected ? Colors.white : brandMuted,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: selected ? brandPurpleDark : brandInk,
                    fontSize: 12,
                    height: 1.25,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              Icon(
                selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                color: selected ? brandPurple : brandBorder,
                size: 18,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GradientButton extends StatelessWidget {
  const _GradientButton({
    required this.onPressed,
    required this.icon,
    required this.label,
  });

  final VoidCallback? onPressed;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: onPressed == null
            ? null
            : const LinearGradient(
                colors: [Color(0xFF6257E8), Color(0xFF9258F1)],
              ),
        color: onPressed == null ? const Color(0xFFD5D3DE) : null,
        borderRadius: BorderRadius.circular(13),
      ),
      child: FilledButton.icon(
        onPressed: onPressed,
        icon: Icon(icon),
        label: Text(label),
        style: FilledButton.styleFrom(
          backgroundColor: Colors.transparent,
          shadowColor: Colors.transparent,
        ),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = brandPurple
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Offset.zero & size,
          const Radius.circular(18),
        ),
      );

    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = distance + 8 < metric.length ? distance + 8 : metric.length;
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += 13;
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
