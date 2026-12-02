import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:poc_app/app_state.dart';
import 'package:poc_app/matching/matcher.dart' as matching;
import 'package:poc_app/matching/remote_matcher.dart';
import 'package:poc_app/models.dart';
import 'package:poc_app/repository/gallery_repository.dart';
import 'package:poc_app/screens/active_upload_screen.dart';
import 'package:poc_app/screens/match_screen.dart';
import 'package:poc_app/theme.dart';

Uint8List _jpeg(int red) {
  final image = img.Image(width: 64, height: 64);
  img.fill(image, color: img.ColorRgb8(red, 80, 120));
  return Uint8List.fromList(img.encodeJpg(image));
}

class _RecordingMatcher extends matching.Matcher {
  final submissions = <List<String>>[];
  RemoteRecognitionException? nextError;
  List<matching.PhotoValidation>? validationResults;

  @override
  String get name => 'Test matcher';

  @override
  Future<MatchOutcome> match({
    required Uint8List probe,
    required List<StoredImage> gallery,
    required CaseType caseType,
    required String fileName,
    int topK = 5,
  }) {
    return matchPhotos(
      photos: [matching.MatchPhoto(bytes: probe, fileName: fileName)],
      gallery: gallery,
      caseType: caseType,
      topK: topK,
    );
  }

  @override
  Future<MatchOutcome> matchPhotos({
    required List<matching.MatchPhoto> photos,
    required List<StoredImage> gallery,
    required CaseType caseType,
    int topK = 5,
    String? submissionId,
  }) async {
    submissions.add(photos.map((photo) => photo.fileName).toList());
    final error = nextError;
    nextError = null;
    if (error != null) {
      throw error;
    }
    return MatchOutcome(
      decision: Decision.noMatch,
      candidates: const [],
      matcherName: name,
      duration: Duration.zero,
      comparisons: 0,
    );
  }

  @override
  Future<List<matching.PhotoValidation>> validatePhotos(
    List<matching.MatchPhoto> photos,
  ) async {
    return validationResults ??
        [
          for (var index = 0; index < photos.length; index++)
            matching.PhotoValidation(photoIndex: index + 1, ready: true),
        ];
  }
}

class _FakeImagePicker extends ImagePicker {
  _FakeImagePicker({
    this.singlePhoto,
    this.multiPhotos = const [],
  });

  final XFile? singlePhoto;
  final List<XFile> multiPhotos;
  var singlePickCount = 0;
  var multiPickCount = 0;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    singlePickCount += 1;
    return singlePhoto;
  }

  @override
  Future<List<XFile>> pickMultiImage({
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    int? limit,
    bool requestFullMetadata = true,
  }) async {
    multiPickCount += 1;
    return multiPhotos;
  }
}

void main() {
  late Directory root;
  late _RecordingMatcher matcher;
  late AppState state;

  setUp(() {
    root = Directory.systemTemp.createTempSync('active_upload_test');
    matcher = _RecordingMatcher();
    state = AppState(
      repository: GalleryRepository(root: root),
      matcher: matcher,
    );
  });

  tearDown(() => root.deleteSync(recursive: true));

  Future<void> pumpScreen(
    WidgetTester tester, {
    List<matching.MatchPhoto>? photos,
    ImagePicker? imagePicker,
  }) async {
    await tester.runAsync(state.initialize);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: ActiveUploadScreen(
          state: state,
          photos: photos ??
              [
                matching.MatchPhoto(bytes: _jpeg(40), fileName: 'front.jpg'),
                matching.MatchPhoto(bytes: _jpeg(120), fileName: 'profile.jpg'),
              ],
          caseType: CaseType.missing,
          imagePicker: imagePicker,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      250,
      scrollable: find.byType(Scrollable).first,
    );
  }

  testWidgets('reviews every photo and submits only the retained selection',
      (tester) async {
    await pumpScreen(tester);

    expect(matcher.submissions, isEmpty);
    expect(find.text('front.jpg'), findsOneWidget);
    expect(find.text('profile.jpg'), findsOneWidget);
    expect(find.text('Replace'), findsNWidgets(2));

    await tester.tap(find.byKey(const ValueKey('remove-photo-1')));
    await tester.pumpAndSettle();

    expect(find.text('profile.jpg'), findsNothing);
    final searchButton = find.byKey(const ValueKey('search-photos-button'));
    await scrollTo(tester, searchButton);
    await tester.tap(searchButton);
    await tester.pumpAndSettle();

    expect(matcher.submissions, [
      ['front.jpg'],
    ]);
    expect(find.text('View result'), findsOneWidget);
  });

  testWidgets('highlights a rejected photo and retains the others for retry',
      (tester) async {
    matcher.nextError = const RemoteRecognitionException(
      'Photo 2 contains more than one person. '
      'Choose a photo showing only the person for this case.',
      photoIndex: 2,
      reasons: ['Choose a photo showing only the person for this case.'],
    );
    await pumpScreen(tester);

    final searchButton = find.byKey(const ValueKey('search-photos-button'));
    await scrollTo(tester, searchButton);
    await tester.tap(searchButton);
    await tester.pumpAndSettle();

    expect(find.text('Try again'), findsOneWidget);
    await scrollTo(tester, find.text('PHOTO 2 • CHECK'));
    expect(find.text('PHOTO 2 • CHECK'), findsOneWidget);
    expect(find.text('front.jpg', skipOffstage: false), findsOneWidget);
    expect(find.text('profile.jpg', skipOffstage: false), findsOneWidget);

    final removeRejected = find.byKey(const ValueKey('remove-photo-1'));
    await tester.ensureVisible(removeRejected);
    await tester.pumpAndSettle();
    await tester.tap(removeRejected);
    await tester.pumpAndSettle();

    expect(find.text('profile.jpg'), findsNothing);
    await scrollTo(tester, searchButton);
    await tester.tap(searchButton);
    await tester.pumpAndSettle();

    expect(matcher.submissions, [
      ['front.jpg', 'profile.jpg'],
      ['front.jpg'],
    ]);
    expect(find.text('View result'), findsOneWidget);
  });

  testWidgets('requires at least one photo before submission', (tester) async {
    await pumpScreen(
      tester,
      photos: [
        matching.MatchPhoto(bytes: _jpeg(40), fileName: 'front.jpg'),
      ],
    );

    await tester.tap(find.byKey(const ValueKey('remove-photo-0')));
    await tester.pumpAndSettle();

    expect(find.text('Add at least one photo'), findsOneWidget);
    final searchButton = find.byKey(const ValueKey('search-photos-button'));
    await scrollTo(tester, searchButton);
    expect(
      tester.widget<FilledButton>(searchButton).onPressed,
      isNull,
    );
    expect(matcher.submissions, isEmpty);
  });

  testWidgets('does not retry an ambiguous remote failure', (tester) async {
    matcher.nextError = const RemoteRecognitionException(
      'The recognition service did not respond in time.',
    );
    await pumpScreen(tester);

    final searchButton = find.byKey(const ValueKey('search-photos-button'));
    await scrollTo(tester, searchButton);
    await tester.tap(searchButton);
    await tester.pumpAndSettle();

    expect(find.text('Try again'), findsNothing);
    expect(find.text('Return to Home'), findsOneWidget);
    expect(matcher.submissions, hasLength(1));
  });

  testWidgets('uses the single-photo picker for the fifth photo',
      (tester) async {
    final picker = _FakeImagePicker(
      singlePhoto: XFile.fromData(_jpeg(200), name: 'fifth.jpg'),
    );
    await pumpScreen(
      tester,
      imagePicker: picker,
      photos: List.generate(
        4,
        (index) => matching.MatchPhoto(
          bytes: _jpeg(30 + index * 30),
          fileName: 'photo-${index + 1}.jpg',
        ),
      ),
    );

    final addButton = find.byKey(const ValueKey('add-photos-button'));
    await scrollTo(tester, addButton);
    await tester.tap(addButton);
    await tester.pumpAndSettle();

    expect(picker.singlePickCount, 1);
    expect(picker.multiPickCount, 0);
    expect(find.byKey(const ValueKey('add-photos-button')), findsNothing);
  });

  testWidgets('shows import placeholders before selected files finish loading',
      (tester) async {
    final loading = Completer<List<matching.MatchPhoto>>();
    await tester.runAsync(state.initialize);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: ActiveUploadScreen(
          state: state,
          caseType: CaseType.missing,
          pendingPhotoCount: 2,
          loadPhotos: () => loading.future,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Preparing your photos'), findsOneWidget);
    expect(find.byKey(const ValueKey('importing-photo-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('importing-photo-1')), findsOneWidget);

    loading.complete([
      matching.MatchPhoto(bytes: _jpeg(40), fileName: 'front.jpg'),
      matching.MatchPhoto(bytes: _jpeg(120), fileName: 'profile.jpg'),
    ]);
    await tester.pumpAndSettle();

    expect(find.text('Review selected photos'), findsOneWidget);
    expect(find.text('front.jpg'), findsOneWidget);
    expect(find.text('profile.jpg'), findsOneWidget);
  });

  testWidgets('opens five selected photos directly in review', (tester) async {
    final picker = _FakeImagePicker(
      multiPhotos: List.generate(
        5,
        (index) => XFile.fromData(
          _jpeg(30 + index * 30),
          name: 'photo-${index + 1}.jpg',
        ),
      ),
    );
    await tester.runAsync(state.initialize);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: MatchScreen(state: state, imagePicker: picker),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final chooseButton = find.text('Choose up to 5 from Gallery');
    await tester.scrollUntilVisible(
      chooseButton,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(chooseButton);
    await tester.pumpAndSettle();

    expect(picker.multiPickCount, 1);
    expect(find.text('Review photos'), findsOneWidget);
    expect(find.byKey(const ValueKey('photo-card-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('photo-card-4')), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text('Search for matches'), findsOneWidget);
  });

  testWidgets('blocks search and explains every rejected photo',
      (tester) async {
    matcher.validationResults = const [
      matching.PhotoValidation(photoIndex: 1, ready: true),
      matching.PhotoValidation(
        photoIndex: 2,
        ready: false,
        error: 'Photo 2 contains more than one person.',
        reasons: ['Choose a photo showing only the person for this case.'],
      ),
    ];
    await pumpScreen(tester);

    expect(find.text('Some photos need attention'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -450));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('photo-issue-1')), findsOneWidget);
    expect(find.text('READY'), findsOneWidget);
    expect(find.text('NEEDS ATTENTION'), findsOneWidget);

    final searchButton = find.byKey(const ValueKey('search-photos-button'));
    await scrollTo(tester, searchButton);
    expect(tester.widget<FilledButton>(searchButton).onPressed, isNull);
    expect(matcher.submissions, isEmpty);
  });
}
